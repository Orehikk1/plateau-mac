import SwiftUI
import AppKit

/// One-page A4 report for a pack: identity, result, run chart, history and
/// observations. Made to be sent to a repairer.
///
/// The observations are measurements in plain words, never advice
/// (owner's rule, 2026-10-19): "C05 was 9 points under the average at the
/// end", not "replace cell 5".
struct PackReport: View {
    let tests: [StoredTest]          // oldest first, same pack
    let grade: String
    var t: StoredTest { tests.last! }

    static let size = CGSize(width: 595, height: 842)   // A4 in points

    private let orange = Color(red: 1.0, green: 0.373, blue: 0.122)
    private let paper = Color(red: 0.925, green: 0.918, blue: 0.898)
    private let ink = Color(red: 0.08, green: 0.082, blue: 0.086)
    private let mute = Color(red: 0.49, green: 0.486, blue: 0.467)
    private let red = Color(red: 0.8, green: 0.2, blue: 0.2)
    private let blue = Color(red: 0.18, green: 0.44, blue: 0.82)

    /// Per-cell analysis from the test's CSV; nil for imported results.
    var behaviour: CellBehaviour? { CellBehaviourStore.behaviour(for: t) }

    var body: some View {
        // Long notes, history or a longer language can overflow A4: then the
        // compact layout (smaller chart, no reading guide) is used instead.
        ViewThatFits(in: .vertical) {
            page(compact: false)
            page(compact: true)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(paper)
        .foregroundStyle(ink)
    }

    private func page(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Black display band, like the app's Bench.
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(tr("PLATEAU")).font(.system(size: 9, weight: .bold, design: .monospaced)).kerning(3)
                    Text(tr("·  PACK TEST REPORT")).font(.system(size: 8, design: .monospaced)).kerning(1.5).opacity(0.6)
                    Spacer()
                    Text(today).font(.system(size: 8, design: .monospaced)).opacity(0.6)
                }
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.serial.isEmpty ? tr("UNKNOWN PACK") : t.serial).font(.system(size: 26, weight: .bold, design: .monospaced))
                        Text(identity).font(.system(size: 8.5, design: .monospaced)).opacity(0.65)
                    }
                    Spacer()
                    VStack(spacing: 2) {
                        Text(grade).font(.system(size: 36, weight: .heavy)).foregroundStyle(ink)
                            .frame(width: 60, height: 60).background(orange).clipShape(RoundedRectangle(cornerRadius: 8))
                        Text(tr("BAND")).font(.system(size: 6.5, weight: .bold, design: .monospaced)).kerning(1.2).opacity(0.6)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "%.2f", t.ahTotal)).font(.system(size: 54, weight: .semibold, design: .monospaced)).kerning(-2)
                    Text(tr("Ah")).font(.system(size: 16, design: .monospaced)).opacity(0.6)
                    Spacer()
                    stat(String(format: "%.0f", t.wattHours), "Wh")
                    stat(String(format: "%.0f %%", t.ahTotal / max(0.1, t.referenceCapacityAh) * 100), String(format: tr("of %.1f Ah"), t.referenceCapacityAh))
                    stat("\(t.rangeI2Km)/\(t.rangeX2Km)", tr("km i2/x2 est."))
                }
                // 8-step meter of the band, TE squares.
                HStack(spacing: 3) {
                    let filled = Int((t.ahTotal / max(0.1, t.referenceCapacityAh) * 10).rounded())
                    ForEach(0..<10, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 1).fill(i < filled ? orange : Color.white.opacity(0.15)).frame(width: 22, height: 6)
                    }
                    Text("0-100 %").font(.system(size: 6.5, design: .monospaced)).opacity(0.5).padding(.leading, 4)
                }
            }
            .padding(24)
            .foregroundStyle(Color(red: 0.95, green: 0.945, blue: 0.93))
            .background(Color(red: 0.055, green: 0.06, blue: 0.065))

            VStack(alignment: .leading, spacing: 10) {
                plate("01", "TEST CONDITIONS")
                Text(conditions).font(.system(size: 9)).fixedSize(horizontal: false, vertical: true)
                if !t.minutes.isEmpty, let b = behaviour {
                    plate("02", tr("EACH CELL AGAINST THE MEDIAN OF THE 23"))
                    ZStack { dotGrid; CellDeviationChart(b: b, ink: ink, faint: mute, orange: orange, alarm: red, high: blue, labelSize: 7.5).padding(6) }
                        .frame(height: compact ? 74 : 96)
                        .background(Color.white.opacity(0.55)).clipShape(RoundedRectangle(cornerRadius: 6))
                    HStack(spacing: 12) {
                        legend(mute, tr("with the others")); legend(orange, tr("40+ mV under at the end"))
                        legend(red, tr("100+ mV under")); legend(blue, tr("30+ mV over"))
                        Text(String(format: tr("x = Ah, 0 to %.2f"), b.endAh)).font(.system(size: 7, design: .monospaced)).foregroundStyle(mute)
                    }
                    if !compact {
                        Text(tr(CellBehaviour.howToRead)).font(.system(size: 6.3)).foregroundStyle(mute).fixedSize(horizontal: false, vertical: true)
                    }
                    plate("03", tr("THE PACK AT THE END OF THE TEST"))
                    packDrawing
                } else if !t.minutes.isEmpty {
                    plate("02", "WEAKEST CELL AGAINST THE AVERAGE")
                    ZStack { dotGrid; chart.padding(4) }.frame(height: 140)
                        .background(Color.white.opacity(0.55)).clipShape(RoundedRectangle(cornerRadius: 6))
                    HStack(spacing: 14) {
                        legend(ink, "average cell"); legend(orange, "weakest cell")
                        Text(String(format: tr("original's 0-130 %% cell scale, %d min"), t.minutes.count)).font(.system(size: 7, design: .monospaced)).foregroundStyle(mute)
                    }
                    plate("03", "THE PACK AT THE END OF THE TEST")
                    packDrawing
                }
                plate(num(2), "OBSERVATIONS")
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(observations.enumerated()), id: \.offset) { i, o in
                        HStack(alignment: .top, spacing: 8) {
                            Text(String(format: "%02d", i + 1)).font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundStyle(paper).padding(.horizontal, 3).background(ink).clipShape(RoundedRectangle(cornerRadius: 2))
                            Text(o).font(.system(size: compact ? 8.3 : 9)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if tests.count > 1 {
                    plate(num(3), "HISTORY OF THIS PACK")
                    ForEach(tests.reversed(), id: \.id) { h in
                        HStack {
                            Text(h.dateText); Spacer()
                            Text(String(format: "%.2f Ah", h.ahTotal)).bold()
                            Text(String(format: "%.0f Wh", h.wattHours)).frame(width: 56, alignment: .trailing)
                        }
                        .font(.system(size: 9, design: .monospaced))
                    }
                }
                if !t.notes.isEmpty {
                    plate(num(tests.count > 1 ? 4 : 3), "NOTES")
                    Text(t.notes).font(.system(size: 9)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Rectangle().fill(ink.opacity(0.2)).frame(height: 0.5)
                Text(tr("Measured values from one bench test under the conditions shown. They describe this test only. They are not a guarantee of range, life or safety, and not a repair instruction. Capacity = 2 A × time to the cutoff; the current is set by the SS01 load, not measured."))
                    .font(.system(size: 6.4)).foregroundStyle(mute).fixedSize(horizontal: false, vertical: true)
            }
            .padding(compact ? 18 : 24)
        }
        .frame(width: Self.size.width, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Section number: the chart is section 02 only when there is minute data.
    private func num(_ n: Int) -> String { String(format: "%02d", t.minutes.isEmpty ? n : n + 2) }

    /// The pack drawn flat, as in the app: 23 cells as they ended the test
    /// (green with the others, orange 3+ points under the average, red 5+),
    /// and the highest temperature each sensor reached.
    private var packDrawing: some View {
        let end = t.minutes.last?.cellPercents ?? []
        let avg = end.isEmpty ? 0 : end.reduce(0, +) / Double(end.count)
        let green = Color(red: 0.26, green: 0.6, blue: 0.38)
        let maxT: [Double] = (0..<4).map { k in (t.tempSensorsNotValid ?? []).contains(k + 1) ? .nan : t.minutes.compactMap { $0.tempsCelsius.count > k ? $0.tempsCelsius[k] : nil }.max() ?? .nan }
        let b = behaviour
        func cell(_ i: Int) -> some View {
            let d = i < end.count ? avg - end[i] : 0
            var c = i >= end.count ? mute.opacity(0.3) : (d >= 5 ? red : (d >= 3 ? orange : green))
            if let b, i < b.cells.count { c = b.cells[i].kind.color(ok: green, orange: orange, alarm: red, high: blue) }
            return RoundedRectangle(cornerRadius: 2).fill(c).frame(maxWidth: .infinity).frame(height: 13)
                .overlay(Text("\(i + 1)").font(.system(size: 6.5, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(0.9)))
        }
        return HStack(alignment: .center, spacing: 16) {
            VStack(spacing: 3) {
                HStack(spacing: 3) { ForEach(0..<12, id: \.self) { cell($0) } }
                HStack(spacing: 3) { ForEach(12..<23, id: \.self) { cell($0) }; Color.clear.frame(maxWidth: .infinity).frame(height: 13) }
            }
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ink.opacity(0.25), lineWidth: 1))
            .overlay(alignment: .top) { RoundedRectangle(cornerRadius: 1.5).fill(ink.opacity(0.3)).frame(width: 22, height: 4).offset(y: -2.5) }
            .frame(width: 300)
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("HIGHEST TEMPERATURE")).font(.system(size: 6.5, weight: .medium, design: .monospaced)).kerning(1).foregroundStyle(mute)
                HStack(spacing: 8) {
                    ForEach(0..<4, id: \.self) { k in
                        HStack(spacing: 3) {
                            Text("T\(k + 1)").font(.system(size: 7, weight: .bold, design: .monospaced)).foregroundStyle(mute)
                            Text(maxT[k].isNaN ? "—" : String(format: "%.1f°", maxT[k])).font(.system(size: 9, weight: .semibold, design: .monospaced)).fixedSize()
                        }
                    }
                }
                HStack(spacing: 8) {
                    if b != nil {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) { legend(green, tr("ok")); legend(blue, tr("30+ mV over")) }
                            HStack(spacing: 8) { legend(orange, tr("40+ mV under")); legend(red, tr("100+ mV under")) }
                        }
                    } else {
                        legend(green, "ok"); legend(orange, "3+ pts under"); legend(red, "5+ pts under")
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
    }

    private func plate(_ n: String, _ title: String) -> some View {
        HStack(spacing: 6) {
            Text(n).font(.system(size: 8, weight: .heavy, design: .monospaced)).foregroundStyle(ink)
                .padding(.horizontal, 4).padding(.vertical, 1).background(orange).clipShape(RoundedRectangle(cornerRadius: 2))
            Text(tr(title)).font(.system(size: 7.5, weight: .bold, design: .monospaced)).kerning(1.3).foregroundStyle(mute)
            Rectangle().fill(ink.opacity(0.25)).frame(height: 0.5)
        }
        .padding(.top, 4)
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(v).font(.system(size: 17, weight: .bold, design: .monospaced))
            Text(l).font(.system(size: 6.5, design: .monospaced)).opacity(0.55)
        }
        .padding(.leading, 14)
    }

    private func legend(_ c: Color, _ l: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 1).fill(c).frame(width: 12, height: 3); Text(tr(l)).font(.system(size: 7, design: .monospaced)) }
    }

    private var dotGrid: some View {
        Canvas { ctx, size in
            var y: CGFloat = 6
            while y < size.height { var x: CGFloat = 6
                while x < size.width { ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.2, height: 1.2)), with: .color(.black.opacity(0.18))); x += 9 }
                y += 9 }
        }
    }

    private var today: String { let f = DateFormatter(); f.dateFormat = "dd.MM.yyyy HH:mm"; return f.string(from: Date()) }

    private var identity: String {
        var p: [String] = []
        if !t.customer.isEmpty { p.append(String(format: tr("owner %@"), t.customer)) }
        if let y = t.packYear { p.append(String(format: tr("label %d"), y)) }
        if !t.revision.isEmpty { p.append(String(format: tr("rev %@"), t.revision)) }
        if let c = t.cellsReplacedYear { p.append(String(format: tr("cells replaced %d"), c) + (t.cellsReplacedKind.map { " (\(tr($0)))" } ?? "")) }
        p.append(String(format: tr("tested %@"), t.dateText))
        return p.joined(separator: " · ")
    }

    private var conditions: String {
        let volts = String(format: "%.0f", t.cutoffVolts)
        let cut = t.isImported ? String(format: tr("Balance %@ on the original program's scale (a real %@ V)"), volts, volts)
                               : String(format: tr("a real %@ V"), volts)
        var s = String(format: tr("Discharge at %.1f A to %@"), t.dischargeCurrentAmps, cut)
            + (t.durationSeconds > 0 ? String(format: tr(", duration %@."), t.durationText) : ".")
        if let tmax = t.maxPackTempCelsius { s += " " + String(format: tr("Highest pack temperature %.1f °C."), tmax) }
        let version = t.appVersion.replacingOccurrences(of: "SL-SS Mac ", with: "").replacingOccurrences(of: "Plateau ", with: "")
        s += " " + (t.isImported ? tr("Result imported from the original program's printed protocol.") : String(format: tr("Measured with Plateau %@."), version))
        return s
    }

    /// Plain-word measurements. Each line states a number and where it came from.
    var observations: [String] {
        var o: [String] = []
        let pct = t.ahTotal / max(0.1, t.referenceCapacityAh) * 100
        o.append(String(format: tr("Capacity %.2f Ah, %.0f %% of a new pack's %.1f Ah (band %@)."), t.ahTotal, pct, t.referenceCapacityAh, grade))
        if let lo = t.minCellVolts, let hi = t.maxCellVolts {
            o.append(String(format: tr("At the end of the test the cells ranged from %.2f V to %.2f V (spread %.2f V)."), lo, hi, hi - lo))
        }
        if let b = behaviour {
            o.append(contentsOf: b.sentences)
        } else if let last = t.minutes.last, !last.cellPercents.isEmpty {
            let avg = last.cellPercents.reduce(0, +) / Double(last.cellPercents.count)
            let sorted = last.cellPercents.enumerated().sorted { $0.element < $1.element }
            let weakest = sorted.prefix(3).filter { avg - $0.element >= 3 }
            if weakest.isEmpty {
                o.append(tr("At the end no cell was more than 3 points under the average on the original's cell scale."))
            } else {
                let list = weakest.map { String(format: tr("C%02d (%.0f points under the average)"), $0.offset + 1, avg - $0.element) }.joined(separator: ", ")
                o.append(String(format: tr("At the end, lowest cells: %@."), list))
            }
            if let split = t.minutes.firstIndex(where: { m in
                guard !m.cellPercents.isEmpty else { return false }
                let a = m.cellPercents.reduce(0, +) / Double(m.cellPercents.count)
                return a - (m.cellPercents.min() ?? a) >= 5 }) {
                o.append(String(format: tr("The weakest cell first fell 5 points under the average at minute %d of %d."), t.minutes[split].minute, t.minutes.count))
            }
        }
        if !t.isImported {
            if t.wentStatusRed {
                var line = t.redAtStart == true
                    ? tr("The pack's BMS reported a fault (status red) from the first reading, before the load started.")
                    : tr("The pack's BMS reported a fault (status red) during the test.")
                if let f = t.bmsFaults, !f.isEmpty { line += " " + String(format: tr("Fault values: %@ (0 on a healthy pack)."), f.joined(separator: ", ")) }
                o.append(line)
            } else {
                o.append(tr("The pack's BMS reported no fault during the test."))
            }
            if let bad = t.tempSensorsNotValid, !bad.isEmpty {
                let names = bad.map { "T\($0)" }.joined(separator: ", ")
                o.append(String(format: tr("The BMS reported %d of 4 temperature sensors as not valid: %@. Their readings are not used in this report."), bad.count, names))
            }
        }
        if tests.count > 1, let first = tests.first {
            let days = t.startedAt.timeIntervalSince(first.startedAt) / 86400
            if days >= 60 {
                o.append(String(format: tr("Measured change since %@: %+.2f Ah."), first.dateText, t.ahTotal - first.ahTotal))
            }
        }
        return o
    }

    private var chart: some View {
        Canvas { ctx, size in
            let m = t.minutes
            guard m.count > 1 else { return }
            let mins = m.map { $0.cellPercents.min() ?? 0 }
            let avgs = m.map { $0.cellPercents.isEmpty ? 0 : $0.cellPercents.reduce(0, +) / Double($0.cellPercents.count) }
            let lo = (mins.min() ?? 0) - 2, hi = (avgs.max() ?? 100) + 2
            func pt(_ i: Int, _ v: Double) -> CGPoint {
                CGPoint(x: Double(i) / Double(m.count - 1) * size.width, y: size.height - (v - lo) / max(1, hi - lo) * size.height)
            }
            for (vals, col, w) in [(avgs, Color(red: 0.08, green: 0.08, blue: 0.09), 1.5), (mins, Color(red: 1.0, green: 0.373, blue: 0.122), 2.2)] {
                var p = Path(); p.move(to: pt(0, vals[0]))
                for i in 1..<vals.count { p.addLine(to: pt(i, vals[i])) }
                ctx.stroke(p, with: .color(col), lineWidth: w)
            }
        }
    }


    /// Writes the report as PDF next to the Library and returns its URL.
    @MainActor
    static func save(tests: [StoredTest], grade: String) -> URL? {
        guard let t = tests.last else { return nil }
        let folder = BatteryLibrary.folder.deletingLastPathComponent().appendingPathComponent("Reports", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let url = folder.appendingPathComponent("\(BatteryLibrary.safe(t.serial.isEmpty ? "unknown" : t.serial))_report_\(f.string(from: Date())).pdf")
        let renderer = ImageRenderer(content: PackReport(tests: tests, grade: grade))
        var box = CGRect(origin: .zero, size: size)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return nil }
        renderer.render { _, draw in
            ctx.beginPDFPage(nil)
            draw(ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }
}
