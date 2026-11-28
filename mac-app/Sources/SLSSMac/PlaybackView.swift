import SwiftUI

/// The timelapse window: a finished run played back with a transport.
///
/// Deliberately self-contained. It draws its own curve and its own cell block
/// from `Playback`'s samples rather than reusing the live screens, because the
/// live screens are wired to `TestSession` and a recorded run being *looked
/// at* must not be able to touch a run being *measured*.
struct PlaybackView: View {
    @StateObject private var playback: Playback
    @Environment(\.dismiss) private var dismiss

    init(test: StoredTest) {
        _playback = StateObject(wrappedValue: Playback(test: test))
    }

    var body: some View {
        VStack(spacing: DS.S.sm) {
            header
            if let error = playback.loadError {
                Banner(text: error, tone: DS.C.warning)
                Spacer()
            } else {
                HStack(alignment: .top, spacing: DS.S.sm) {
                    curvePanel
                    readouts.frame(width: 280)
                }
                if let b = behaviour { behaviourPanel(b).frame(height: 190) }
                cellPanel.frame(height: 150)
            }
            transport
        }
        .padding(DS.S.md)
        .frame(minWidth: 960, minHeight: 800)
        .pageBackground()
        .onAppear { playback.load() }
        .onDisappear { playback.pause() }
    }

    private var header: some View {
        HStack(spacing: DS.S.sm) {
            Text(tr("Timelapse"))
                .font(DS.F.sectionTitle)
                .textCase(.uppercase)
                .kerning(DS.tracking)
                .foregroundStyle(DS.C.textSecondary)
            Text(playback.test.serial.isEmpty ? "— no serial —" : playback.test.serial)
                .font(DS.F.value)
                .foregroundStyle(DS.C.text)
            Text(playback.test.dateText)
                .font(DS.F.micro)
                .foregroundStyle(DS.C.textTertiary)
            Spacer()
            Button(tr("Close")) { dismiss() }.buttonStyle(.plain)
                .font(DS.F.key)
                .foregroundStyle(DS.C.textSecondary)
        }
    }

    // MARK: Curve

    private var curvePanel: some View {
        Panel(title: tr("Discharge curve"), plate: "50", mark: DS.C.markMeasure,
              accessory: playback.samples.isEmpty ? tr("loading") : String(format: tr("%d samples · drag the line"), playback.samples.count),
              fills: true, contentFills: true) {
            GeometryReader { geo in
                Canvas { ctx, size in
                    let pts = playback.samples.compactMap { $0.packVoltage }
                    guard pts.count > 1, let lo = pts.min(), let hi = pts.max(), hi > lo else { return }
                    let total = Double(playback.samples.count - 1)

                    func point(_ i: Int, _ v: Double) -> CGPoint {
                        CGPoint(x: size.width * Double(i) / total,
                                y: size.height * (1 - (v - lo) / (hi - lo)))
                    }

                    // The whole run in a dim trace, so the shape of what is
                    // coming is visible while the played part draws over it.
                    var ghost = Path()
                    for (i, s) in playback.samples.enumerated() {
                        guard let v = s.packVoltage else { continue }
                        let p = point(i, v)
                        if ghost.isEmpty { ghost.move(to: p) } else { ghost.addLine(to: p) }
                    }
                    ctx.stroke(ghost, with: .color(DS.C.textTertiary.opacity(0.25)), lineWidth: 1)

                    var drawn = Path()
                    for (i, s) in playback.samples.enumerated() where i <= playback.index {
                        guard let v = s.packVoltage else { continue }
                        let p = point(i, v)
                        if drawn.isEmpty { drawn.move(to: p) } else { drawn.addLine(to: p) }
                    }
                    ctx.stroke(drawn, with: .color(DS.C.accent), lineWidth: 1.6)

                    if let v = playback.current?.packVoltage {
                        let p = point(playback.index, v)
                        ctx.stroke(Path { $0.move(to: CGPoint(x: p.x, y: 0))
                                          $0.addLine(to: CGPoint(x: p.x, y: size.height)) },
                                   with: .color(DS.C.accent.opacity(0.35)), lineWidth: 1)
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)),
                                 with: .color(DS.C.accent))
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                // Drag (or click) anywhere on the curve to move the line there.
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    playback.pause()
                    playback.seek(toFraction: max(0, min(1, g.location.x / max(1, geo.size.width))))
                })
                .onHover { inside in (inside ? NSCursor.resizeLeftRight : NSCursor.arrow).set() }
            }
        }
    }

    // MARK: Readouts

    private var readouts: some View {
        Panel(title: tr("At this moment"), plate: "51", mark: DS.C.markMeasure, fills: true) {
            HeadlineValue(label: tr("PACK VOLTAGE"),
                          value: playback.current?.packVoltage.map { String(format: "%.2f", $0) } ?? "—",
                          unit: "V",
                          font: DS.F.valueLarge)
            row(tr("Elapsed"), playback.elapsedText)
            row(tr("Amp-hours"), playback.current.map { String(format: "%.3f Ah", $0.ah) } ?? "—")
            row(tr("Cell spread"), spreadText)
            row(tr("Lowest cell"), extreme(low: true))
            row(tr("Highest cell"), extreme(low: false))
            if let f = behaviour?.order.first {
                row(tr("Left the others first"), String(format: "%@ · %.2f Ah", f.name, f.leftAtAh ?? 0))
            }
            Divider().overlay(DS.C.border)
            row(tr("Result"), String(format: "%.2f Ah", playback.test.ahTotal))
            row(tr("Of reference"), String(format: "%.0f %%", playback.test.capacityPercent))
            Spacer(minLength: 0)
        }
    }

    private var spreadText: String {
        guard let c = playback.current?.cellsVolts, let lo = c.min(), let hi = c.max(), c.count > 1
        else { return "—" }
        return String(format: "%.3f V", hi - lo)
    }

    // MARK: Cells

    /// Per-cell analysis of the whole run, from the same CSV.
    private var behaviour: CellBehaviour? { CellBehaviourStore.behaviour(for: playback.test) }

    private func extreme(low: Bool) -> String {
        guard let c = playback.current?.cellsVolts, c.count == 23,
              let v = low ? c.min() : c.max(), let i = c.firstIndex(of: v) else { return "—" }
        let median = c.sorted()[11]
        return String(format: "C%02d %.3f V %+.0f mV", i + 1, v, (v - median) * 1000)
    }

    private func behaviourPanel(_ b: CellBehaviour) -> some View {
        Panel(title: tr("Each cell against the median, whole run"), plate: "54", mark: DS.C.markMeasure,
              accessory: b.order.first.map { String(format: tr("%@ left the others first"), $0.name) } ?? tr("all cells together"),
              fills: true, contentFills: true) {
            GeometryReader { geo in
                CellDeviationChart(b: b, ink: DS.C.text, faint: DS.C.textTertiary, orange: DS.C.accent,
                                   alarm: DS.C.alarm, high: P.high, playheadAh: playback.current?.ah, labelSize: 10)
                    .contentShape(Rectangle())
                    // Same drag as on the curve; the chart keeps 46 pt on the right for names.
                    .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                        playback.pause()
                        let f = max(0, min(1, g.location.x / max(1, geo.size.width - 46)))
                        playback.seek(toAh: f * b.endAh)
                    })
                    .onHover { inside in (inside ? NSCursor.resizeLeftRight : NSCursor.arrow).set() }
            }
        }
    }

    /// The 23 cells at this moment, each against the median of the 23: a bar
    /// up is above the others, a bar down is below. The pack's own voltage
    /// drop cancels out, so a 20 mV difference is as visible as a 2 V one.
    private var cellPanel: some View {
        Panel(title: tr("Cells at this moment, against the median"), plate: "52", mark: DS.C.markMeasure,
              fills: true, contentFills: true) {
            let cells = playback.current?.cellsVolts ?? []
            if cells.count != 23 {
                Text(tr("This run recorded no per-cell samples."))
                    .font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
            } else {
                let median = cells.sorted()[11]
                let devs = cells.map { ($0 - median) * 1000 }
                let scale = max(60, (devs.map { abs($0) }.max() ?? 60))
                let kinds = behaviour?.cells.map { $0.kind }
                HStack(alignment: .center, spacing: 3) {
                    ForEach(0..<23, id: \.self) { i in
                        let d = devs[i]
                        let col: Color = d <= -CellBehaviour.farMV ? DS.C.alarm
                            : (d <= -CellBehaviour.leaveMV ? DS.C.accent
                            : (d >= CellBehaviour.highMV ? P.high : (kinds.map { $0[i] == .even ? DS.C.textTertiary : $0[i].color(ok: DS.C.textTertiary, orange: DS.C.accent, alarm: DS.C.alarm, high: P.high).opacity(0.6) } ?? DS.C.textTertiary)))
                        VStack(spacing: 2) {
                            GeometryReader { geo in
                                let h = geo.size.height / 2
                                let len = max(1.5, CGFloat(abs(d) / scale) * h)
                                ZStack(alignment: .topLeading) {
                                    Rectangle().fill(DS.C.border).frame(height: 1).offset(y: h)
                                    Rectangle().fill(col)
                                        .frame(width: geo.size.width, height: len)
                                        .offset(y: d >= 0 ? h - len : h)
                                }
                            }
                            Text("\(i + 1)").font(.system(size: 9, design: .monospaced)).foregroundStyle(DS.C.textTertiary)
                        }
                        .help(String(format: "C%02d  %.3f V, %+.0f mV against the median", i + 1, cells[i], d))
                    }
                }
            }
        }
    }

    /// Bar height on the vendor's own fixed 2–4 V scale, so a bar here means
    /// the same thing it means on the live screen.
    private func bar(for v: Double) -> Double {
        max(0, min(1, (v - 2.0) / 2.0))
    }

    // MARK: Transport

    private var transport: some View {
        Panel(title: tr("Transport"), plate: "53", mark: DS.C.markRecord) {
            HStack(spacing: DS.S.sm) {
                key("◀◀") { playback.step(-25) }
                key(playback.playing ? "❙❙" : "▶") { playback.toggle() }
                key("▶▶") { playback.step(25) }

                Spacer().frame(width: DS.S.lg)

                ForEach(Playback.speeds, id: \.self) { s in
                    key(speedLabel(s), on: playback.speed == s) { playback.speed = s }
                }
                Spacer(minLength: 0)
                Text(playback.elapsedText)
                    .font(DS.F.value).monospacedDigit()
                    .foregroundStyle(DS.C.text)
                Text(String(format: tr("of %@"), totalText))
                    .font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
            }
            Slider(value: Binding<Double>(
                get: {
                    guard playback.samples.count > 1 else { return 0 }
                    return Double(playback.index) / Double(playback.samples.count - 1)
                },
                set: { (f: Double) in playback.pause(); playback.seek(toFraction: f) }
            ))
            .controlSize(.small)
        }
    }

    private var totalText: String {
        let t = Int(playback.duration)
        return String(format: "%02d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
    }

    private func speedLabel(_ s: Double) -> String { "\(Int(s))×" }

    private func key(_ legend: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(legend)
                .font(DS.F.key)
                .foregroundStyle(on ? DS.C.keyLegendInverse : DS.C.keyLegend)
                .padding(.horizontal, DS.S.md)
                .padding(.vertical, DS.S.xs)
                .background(on ? DS.C.keyOn : DS.C.keyFace)
                .clipShape(RoundedRectangle(cornerRadius: DS.radiusKey))
        }
        .buttonStyle(.plain)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(DS.F.body).foregroundStyle(DS.C.textSecondary)
            Spacer(minLength: DS.S.sm)
            Text(value).font(DS.F.value).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(value == "—" ? DS.C.textTertiary : DS.C.text)
        }
    }
}
