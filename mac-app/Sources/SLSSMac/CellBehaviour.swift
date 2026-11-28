import SwiftUI

/// How each of the 23 cells behaved during one discharge, measured against the
/// other cells (owner, 21 Oct: "which cell died first, which discharges faster").
///
/// Every cell is compared with the median of the 23 at the same moment, so the
/// pack's own voltage drop cancels out and only the differences stay. From that:
/// which cell left the others first and at how many Ah, which one first went
/// under 3.0 V, and how far each one ended above or below the median.
///
/// Measurements only (owner's rule): the sentences say what the cells did,
/// never what to do with them. Cell readings step in 7.8 mV (raw / 128), so
/// the thresholds are a few steps wide.
struct CellBehaviour {

    enum Kind { case fellFirst, low, even, high }

    struct Cell: Identifiable {
        let index: Int
        var id: Int { index }
        var name: String { String(format: "C%02d", index + 1) }
        /// Against the median early in the run (2–10 % of the Ah), in mV.
        let startMV: Double
        /// Against the median at the end of the run, in mV.
        let endMV: Double
        let endVolts: Double
        /// First Ah where the cell was 40 mV under the median and stayed away.
        let leftAtAh: Double?
        /// First Ah where the cell was under 3.0 V.
        let under3VAtAh: Double?
        let kind: Kind
    }

    /// mV under the median that counts as "left the others".
    static let leaveMV = 40.0
    /// mV under the median at the end that is drawn red.
    static let farMV = 100.0
    /// mV above the median at the end that counts as "stayed high".
    static let highMV = 30.0

    let cells: [Cell]
    /// Mean deviation per cell in steps of the run, for the chart. mV.
    let trace: [(ah: Double, devMV: [Double])]
    let endAh: Double
    /// Ah where the middle cell (median) went under 3.0 V; nil if it never did.
    var medianUnder3VAh: Double? = nil

    /// Cells that left the others, first one first.
    var order: [Cell] {
        cells.filter { $0.leftAtAh != nil && $0.endMV <= -Self.leaveMV }
             .sorted { ($0.leftAtAh ?? 99) < ($1.leftAtAh ?? 99) }
    }
    var high: [Cell] { cells.filter { $0.kind == .high }.sorted { $0.endMV > $1.endMV } }
    var allEven: Bool { order.isEmpty && high.isEmpty }

    // MARK: Analysis

    /// `rows`: Ah and 23 cell volts per sample, in time order.
    static func analyse(_ rows: [(ah: Double, cells: [Double])]) -> CellBehaviour? {
        let good = rows.filter { $0.cells.count == 23 && !$0.cells.contains(where: { $0 <= 0 }) }
        guard good.count >= 20, let endAh = good.last?.ah, endAh > 0.1 else { return nil }

        // Bins of 0.02 Ah (about 36 s at 2 A): the cells are only read every
        // few seconds, and a bin mean smooths the 7.8 mV steps.
        let width = max(0.02, endAh / 400)
        var bins: [(ah: Double, dev: [Double], volts: [Double], n: Int)] = []
        for r in good {
            let sorted = r.cells.sorted()
            let median = sorted[11]
            let b = Int(r.ah / width)
            if bins.isEmpty || Int(bins[bins.count - 1].ah / width) != b {
                bins.append((r.ah, Array(repeating: 0, count: 23), Array(repeating: 0, count: 23), 0))
            }
            let k = bins.count - 1
            for i in 0..<23 {
                bins[k].dev[i] += (r.cells[i] - median) * 1000
                bins[k].volts[i] += r.cells[i]
            }
            bins[k].n += 1
        }
        let mean = bins.map { b in
            (ah: b.ah, dev: b.dev.map { $0 / Double(b.n) }, volts: b.volts.map { $0 / Double(b.n) })
        }
        guard let last = mean.last else { return nil }

        let early = mean.filter { $0.ah >= endAh * 0.02 && $0.ah <= endAh * 0.10 }
        let startRows = early.isEmpty ? Array(mean.prefix(3)) : early

        var cells: [Cell] = []
        for i in 0..<23 {
            let start = startRows.map { $0.dev[i] }.reduce(0, +) / Double(startRows.count)
            let end = last.dev[i]
            // Left the others: 40 mV under the median, and never back within
            // half of that afterwards.
            var left: Double?
            for (k, b) in mean.enumerated() where b.dev[i] <= -leaveMV {
                if mean[k...].allSatisfy({ $0.dev[i] <= -leaveMV / 2 }) { left = b.ah; break }
            }
            let under3 = mean.first(where: { $0.volts[i] < 3.0 })?.ah
            let kind: Kind = end <= -farMV ? .fellFirst : (end <= -leaveMV ? .low : (end >= highMV ? .high : .even))
            cells.append(Cell(index: i, startMV: start, endMV: end, endVolts: last.volts[i],
                              leftAtAh: left, under3VAtAh: under3, kind: kind))
        }
        let step = max(1, mean.count / 240)
        var trace: [(ah: Double, devMV: [Double])] = []
        for k in stride(from: 0, to: mean.count, by: step) { trace.append((mean[k].ah, mean[k].dev)) }
        if trace.last?.ah != last.ah { trace.append((last.ah, last.dev)) }
        let medianUnder3 = mean.first(where: { $0.volts.sorted()[11] < 3.0 })?.ah
        return CellBehaviour(cells: cells, trace: trace, endAh: endAh, medianUnder3VAh: medianUnder3)
    }

    // MARK: Words

    /// Plain measurement sentences, in the order a repairer reads them.
    var sentences: [String] {
        var s: [String] = []
        if allEven {
            s.append(String(format: tr("All 23 cells stayed within %.0f mV of the median to the end of the test."), Self.leaveMV))
            return s
        }
        if let first = order.first {
            var line = String(format: tr("%@ left the other cells first: %.0f mV under the median from %.2f Ah"), first.name, Self.leaveMV, first.leftAtAh ?? 0)
            if let u = first.under3VAtAh {
                line += String(format: tr(", under 3.0 V at %.2f Ah"), u)
                // How much earlier than the middle cell: the charge it lacks,
                // measured in Ah of the same run (shown when clearly above the 0.02 Ah step).
                if let m = medianUnder3VAh, m - u >= 0.04 {
                    line += String(format: tr(" (%.2f Ah before the middle cell)"), m - u)
                }
            }
            line += String(format: tr(", ended at %.2f V (%.0f mV under the median)."), first.endVolts, -first.endMV)
            s.append(line)
        }
        let rest = order.dropFirst()
        if !rest.isEmpty {
            let list = rest.prefix(4).map { String(format: tr("%@ from %.2f Ah (ended %.0f mV under)"), $0.name, $0.leftAtAh ?? 0, -$0.endMV) }
            s.append(tr("Then: ") + list.joined(separator: ", ") + (rest.count > 4 ? String(format: tr(" and %d more."), rest.count - 4) : "."))
        }
        if !high.isEmpty {
            let names = high.prefix(4).map { $0.name }.joined(separator: ", ")
            var line = String(format: tr("%@ stayed above the other cells: up to %.0f mV over the median at the end"), names, high[0].endMV)
            if let h = high.first, h.startMV >= 15 {
                line += String(format: tr(" (%@ was already %.0f mV over at the start)"), h.name, h.startMV)
            }
            s.append(line + ".")
        }
        return s
    }

    /// One line in everyday words for the top of the card.
    var plainHeadline: String {
        if let f = order.first {
            return String(format: tr("Weakest cell: %@. It ran out first, at %.2f Ah of %.2f Ah."), f.name, f.leftAtAh ?? 0, endAh)
        }
        if let h = high.first {
            return String(format: tr("No cell ran out early. %@ stayed fuller than the others."), h.name)
        }
        return tr("All 23 cells worked the same. No cell ran out early in this test.")
    }

    /// The three colours in everyday words (owner, 21 Oct: "user friendly").
    static let plainRed = "Red / orange: ran out early. These are the weakest cells. The whole pack stops when the first of them is empty, so they decide how far the Segway goes."
    static let plainBlue = "Blue: stayed fuller than the others at the end. The cell holds more than the rest, or got more charge than the rest (the pack is not balanced)."
    static let plainGrey = "Grey: normal. The cell did the same as most of the others."

    /// Does the same cell leave first in more than one test of this pack?
    /// `earlier`: date text and analysis of each earlier test with cell data.
    func repeatLine(earlier: [(date: String, b: CellBehaviour)]) -> String? {
        guard let f = order.first, !earlier.isEmpty else { return nil }
        let same = earlier.filter { $0.b.order.first?.index == f.index }
        if same.isEmpty {
            return String(format: tr("%@ did not run out first in the %d earlier test(s) with cell data."), f.name, earlier.count)
        }
        return String(format: tr("%@ also ran out first in %d of %d earlier test(s): %@."), f.name, same.count, earlier.count,
                      same.map { $0.date }.joined(separator: ", "))
    }

    /// What the reading means, for the "i" tips and the PDF. Explains, never advises.
    static let howToRead = "How to read this: every cell is compared with the median of the 23 at the same moment. The pack's charge ends when its weakest cell runs out, so a cell that leaves the others first holds less charge than the rest. A cell that stays above the others at the end held more charge, or was charged further than the rest. Readings step in 7.8 mV."

    // MARK: Loading a saved test

    /// Reads the test's second-by-second CSV. Nil for results imported from
    /// the original program, which have no per-cell samples.
    static func load(stem: String) -> CellBehaviour? {
        let folder = BatteryLibrary.folder
        guard let all = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return nil }
        let csvs: [URL] = all.filter { u in
            u.pathExtension == "csv" && u.deletingPathExtension().lastPathComponent.hasPrefix(stem)
        }
        guard let url = csvs.min(by: { $0.lastPathComponent < $1.lastPathComponent }),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var rows: [(ah: Double, cells: [Double])] = []
        // components(separatedBy:) also splits "\r\n", which Swift counts as one character.
        for line in text.components(separatedBy: .newlines).dropFirst() {
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count >= 27, let ah = Double(f[3]) else { continue }
            let c = (4..<27).compactMap { Double(f[$0]) }
            if c.count == 23 { rows.append((ah, c)) }
        }
        return analyse(rows)
    }
}

/// One analysis per saved test, read once.
@MainActor
enum CellBehaviourStore {
    private static var cache: [String: CellBehaviour?] = [:]

    static func behaviour(for t: StoredTest) -> CellBehaviour? {
        if t.isImported { return nil }
        if let hit = cache[t.fileStem] { return hit }
        let b = CellBehaviour.load(stem: t.fileStem)
        cache[t.fileStem] = b
        return b
    }
}

/// Colours of the cell kinds, the same everywhere (app, timelapse, PDF).
extension CellBehaviour.Kind {
    func color(ok: Color, orange: Color, alarm: Color, high: Color) -> Color {
        switch self {
        case .fellFirst: return alarm
        case .low: return orange
        case .high: return high
        case .even: return ok
        }
    }
}

/// 23 thin lines, each cell against the median over the run. Zero = the
/// median; the band is ±40 mV. Cells that left the others or stayed high are
/// drawn in their colour and named at the right edge; the rest stay grey.
struct CellDeviationChart: View {
    let b: CellBehaviour
    var ink: Color
    var faint: Color
    var orange: Color
    var alarm: Color
    var high: Color
    /// Draws a playhead at this Ah (timelapse).
    var playheadAh: Double? = nil
    var labelSize: CGFloat = 9

    var body: some View {
        Canvas { ctx, size in
            guard b.trace.count > 1 else { return }
            let all = b.trace.flatMap { $0.devMV }
            let lo = min(-60, (all.min() ?? -60) - 10), hi = max(60, (all.max() ?? 60) + 10)
            let right: CGFloat = 46
            let w = size.width - right
            func pt(_ ah: Double, _ mv: Double) -> CGPoint {
                CGPoint(x: ah / max(0.01, b.endAh) * w, y: size.height - (mv - lo) / (hi - lo) * size.height)
            }
            // ±40 mV band and the median line.
            let top = pt(0, CellBehaviour.leaveMV).y, bottom = pt(0, -CellBehaviour.leaveMV).y
            ctx.fill(Path(CGRect(x: 0, y: top, width: w, height: bottom - top)), with: .color(faint.opacity(0.18)))
            ctx.stroke(Path { $0.move(to: pt(0, 0)); $0.addLine(to: pt(b.endAh, 0)) }, with: .color(ink.opacity(0.45)), lineWidth: 0.8)
            ctx.draw(Text(tr("0 = median · band ±40 mV")).font(.system(size: labelSize - 1, design: .monospaced)).foregroundColor(ink.opacity(0.5)),
                     at: CGPoint(x: 4, y: labelSize / 2 + 1), anchor: .leading)
            // Grey cells first, coloured on top.
            let ordered = b.cells.sorted { ($0.kind == .even ? 0 : 1) < ($1.kind == .even ? 0 : 1) }
            for c in ordered {
                let col = c.kind.color(ok: faint, orange: orange, alarm: alarm, high: high)
                var p = Path()
                for (k, r) in b.trace.enumerated() {
                    let q = pt(r.ah, r.devMV[c.index])
                    if k == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
                ctx.stroke(p, with: .color(col.opacity(c.kind == .even ? 0.55 : 1)), lineWidth: c.kind == .even ? 0.8 : 1.8)
            }
            // Names at the right edge: the cells that left first and the
            // highest ones get a name, pushed apart so they never overlap.
            // Most important first (first to leave, highest, then the rest),
            // only as many as fit the height.
            let gap = labelSize + 2
            let fit = max(1, Int(size.height / gap))
            var priority: [CellBehaviour.Cell] = []
            for k in 0..<5 {
                if k < b.order.count { priority.append(b.order[k]) }
                if k < min(3, b.high.count) { priority.append(b.high[k]) }
            }
            let named = Array(priority.prefix(fit))
            var labels: [(y: CGFloat, name: String, col: Color)] = named.map { c in
                (pt(b.endAh, c.endMV).y, c.name, c.kind.color(ok: faint, orange: orange, alarm: alarm, high: high))
            }
            labels.sort { $0.y < $1.y }
            for k in labels.indices {
                labels[k].y = max(labels[k].y, k == 0 ? labelSize / 2 + 1 : labels[k - 1].y + gap)
            }
            if let lastY = labels.last?.y, lastY > size.height - labelSize / 2 - 1 {
                let shift = lastY - (size.height - labelSize / 2 - 1)
                for k in labels.indices.reversed() {
                    let limit = k == labels.count - 1 ? labels[k].y - shift : labels[k + 1].y - gap
                    labels[k].y = min(labels[k].y, limit)
                }
            }
            for l in labels {
                ctx.draw(Text(l.name).font(.system(size: labelSize, weight: .bold, design: .monospaced)).foregroundColor(l.col),
                         at: CGPoint(x: w + 6, y: l.y), anchor: .leading)
            }
            if let a = playheadAh {
                let x = pt(a, 0).x
                ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) },
                           with: .color(orange.opacity(0.6)), lineWidth: 1)
            }
        }
    }
}
