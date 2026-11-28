import SwiftUI
import Charts

/// Live "each cell against the median" chart for the Discharge page (IDEAS
/// N66, repairer's request 23 Oct: "under the top graph the cells must be
/// comparable, to see at which point a cell starts to drop sharply").
///
/// Same x scale (minutes, 0...xMax) and the same fixed-width y labels as the
/// discharge curve above it, so a moment on the curve sits straight above the
/// same moment here. The lines are drawn in one Canvas over the chart's plot
/// area (cheap at 1 Hz), downsampled to about one point per pixel column.
struct LiveCellChart: View {
    let samples: [Sample]
    let xMax: Double

    struct Onset { let cell: Int; let minute: Double; let packVolts: Double?; let ah: Double }

    /// mV against the median per bucket: (minute, 23 deviations).
    static func series(_ samples: [Sample], xMax: Double, buckets: Int = 320) -> [(x: Double, d: [Double])] {
        guard xMax > 0 else { return [] }
        var out: [(x: Double, d: [Double])] = []
        var lastBucket = -1
        for s in samples where s.cellsVolts.count == 23 && s.cellsVolts.contains(where: { $0 > 0 }) {
            let b = Int(s.minutes / xMax * Double(buckets))
            let med = s.cellsVolts.sorted()[11]
            let d = s.cellsVolts.map { ($0 - med) * 1000 }
            if b == lastBucket, !out.isEmpty { out[out.count - 1] = (s.minutes, d) } else { out.append((s.minutes, d)); lastBucket = b }
        }
        return out
    }

    /// The first cell that went 40 mV under the median and is still 20 mV+
    /// under now (CellBehaviour's "left the others", read live). Scans the
    /// samples once per new reading: the result is cached, because the page
    /// asks for it from three places every second.
    @MainActor private static var onsetCache: (count: Int, scanned: Int, first: [Int: Int], value: Onset?) = (-1, 0, [:], nil)

    @MainActor static func onset(_ samples: [Sample]) -> Onset? {
        if onsetCache.count == samples.count { return onsetCache.value }
        if samples.count < onsetCache.count { onsetCache = (-1, 0, [:], nil) }   // new run
        // first sample index where each cell went 40 mV+ under (incremental)
        var first = onsetCache.first
        for k in onsetCache.scanned..<samples.count {
            let c = samples[k].cellsVolts
            guard c.count == 23, c.contains(where: { $0 > 0 }) else { continue }
            let med = c.sorted()[11]
            for (i, v) in c.enumerated() where first[i] == nil && (v - med) * 1000 <= -40 { first[i] = k }
        }
        var value: Onset? = nil
        if let last = samples.last(where: { $0.cellsVolts.count == 23 }) {
            let lastMed = last.cellsVolts.sorted()[11]
            let still = first.filter { (last.cellsVolts[$0.key] - lastMed) * 1000 <= -20 }
            if let (cell, k) = still.min(by: { $0.value < $1.value }).map({ ($0.key, $0.value) }) {
                let s = samples[k]
                value = Onset(cell: cell, minute: s.minutes, packVolts: s.packVoltage, ah: s.ah)
            }
        }
        onsetCache = (samples.count, samples.count, first, value)
        return value
    }

    static func color(_ mV: Double) -> Color {
        mV <= -100 ? DS.C.alarm : mV <= -40 ? DS.C.accent : mV >= 30 ? Color(red: 0.36, green: 0.61, blue: 0.94) : DS.C.textTertiary
    }

    @MainActor private static var seriesCache: (key: String, value: [(x: Double, d: [Double])]) = ("", [])

    @MainActor static func cachedSeries(_ samples: [Sample], xMax: Double) -> [(x: Double, d: [Double])] {
        let key = "\(samples.count)|\(xMax)"
        if seriesCache.key == key { return seriesCache.value }
        let v = series(samples, xMax: xMax)
        seriesCache = (key, v)
        return v
    }

    var body: some View {
        let data = Self.cachedSeries(samples, xMax: xMax)
        let latest = data.last?.d ?? []
        let reach = max(60, min(220, (data.flatMap(\.d).map { abs($0) }.max() ?? 0) + 15))
        let onset = Self.onset(samples)
        Chart {
            RectangleMark(xStart: .value("m", 0), xEnd: .value("m", xMax), yStart: .value("mV", -40), yEnd: .value("mV", 40))
                .foregroundStyle(DS.C.textTertiary.opacity(0.08))
            RuleMark(y: .value("median", 0)).foregroundStyle(DS.C.textTertiary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
            if let o = onset {
                RuleMark(x: .value("m", o.minute))
                    .foregroundStyle(DS.C.accent.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
        }
        .chartXScale(domain: 0...xMax)
        .chartYScale(domain: -reach...reach)
        .chartPlotStyle { $0.clipped() }
        .chartXAxis { AxisMarks { _ in AxisGridLine() } }
        .chartYAxis { AlignedAxis.marks(values: [-reach.rounded(), -40, 0, 40, reach.rounded()], format: { String(format: "%+.0f", $0) }) }
        .chartOverlay { proxy in
            GeometryReader { geo in
                if let plot = AlignedAxis.plotRect(proxy, geo) {
                    Canvas { ctx, _ in
                        guard data.count > 1, latest.count == 23 else { return }
                        func pt(_ x: Double, _ y: Double) -> CGPoint? {
                            guard let px = proxy.position(forX: x), let py = proxy.position(forY: max(-reach, min(reach, y))) else { return nil }
                            return CGPoint(x: plot.minX + px, y: plot.minY + py)
                        }
                        // grey first, the coloured (standing-out) cells on top
                        let order = (0..<23).sorted { abs(latest[$0]) < abs(latest[$1]) }
                        for i in order {
                            var path = Path(); var started = false
                            for r in data { if let p = pt(r.x, r.d[i]) { if started { path.addLine(to: p) } else { path.move(to: p); started = true } } }
                            let c = Self.color(latest[i])
                            let marked = c != DS.C.textTertiary
                            ctx.stroke(path, with: .color(marked ? c : c.opacity(0.45)), lineWidth: marked ? 1.6 : 0.8)
                            if marked, let end = data.last, let p = pt(end.x, end.d[i]) {
                                ctx.draw(Text(String(format: "C%02d", i + 1)).font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundColor(c),
                                         at: CGPoint(x: p.x + 4, y: p.y), anchor: .leading)
                            }
                        }
                        if let o = onset, let p = pt(o.minute, -reach * 0.82) {
                            let label = String(format: tr("C%02d left the others · pack %@ · %.2f Ah"), o.cell + 1,
                                               o.packVolts.map { String(format: "%.1f V", $0) } ?? "--", o.ah)
                            ctx.draw(Text(label).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundColor(DS.C.accent),
                                     at: CGPoint(x: min(p.x + 6, plot.maxX - 4), y: p.y), anchor: p.x + 6 > plot.maxX - 260 ? .trailing : .leading)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .overlay {
            if data.isEmpty {
                Text(tr("Each cell against the middle one appears here once a test runs, on the same timeline as the curve above."))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(DS.C.textTertiary)
                    .multilineTextAlignment(.center).frame(maxWidth: 460).allowsHitTesting(false)
            }
        }
    }
}

/// Shared y-axis so the curve and the cell chart have the same plot width.
enum AlignedAxis {
    static let labelWidth: CGFloat = 38

    static func marks(values: [Double], format: @escaping (Double) -> String) -> some AxisContent {
        AxisMarks(position: .trailing, values: values) { v in
            AxisGridLine()
            AxisValueLabel {
                if let d = v.as(Double.self) {
                    Text(format(d)).font(.system(size: 10, design: .monospaced)).frame(width: labelWidth, alignment: .trailing)
                }
            }
        }
    }

    static func plotRect(_ proxy: ChartProxy, _ geo: GeometryProxy) -> CGRect? {
        if #available(macOS 14.0, *) {
            guard let a = proxy.plotFrame else { return nil }
            return geo[a]
        } else {
            return geo[proxy.plotAreaFrame]
        }
    }
}
