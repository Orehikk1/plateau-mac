import SwiftUI

/// The four minute-by-minute diagrams the original draws side by side, plus
/// the status column between the first two.
///
/// They all share one vertical time axis: minute 1 at the top, each further
/// minute appended downward. That shared axis is the whole point — you read
/// across a row to see what every measurement was doing at the same moment.
///
/// Colours come from `VendorRamp`, which is sampled from the bitmaps that
/// ship with the original. See `ORIGINAL-UI.md` §4.
struct MinuteDiagrams: View {
    let rows: [MinuteRow]
    /// Minimum number of minute-slots to draw, so an empty or short run still
    /// shows the frame it will fill rather than collapsing.
    var minimumRows: Int = 120

    var body: some View {
        HStack(alignment: .top, spacing: DS.S.sm) {
            ColorLegends()
                .frame(width: 74)
            // The waterfall takes whatever width is left; the rest are sized
            // to their content. Everything shares the full available height,
            // so the group grows with the window instead of leaving a void
            // under a fixed-height box.
            diagram(title: "Waterfall — cells", width: nil) { Waterfall(rows: rows, minimumRows: minimumRows) }
            diagram(title: "Status", width: 26) { StatusColumn(rows: rows, minimumRows: minimumRows) }
            diagram(title: "Ah", width: 104) { AhDiagram(rows: rows, minimumRows: minimumRows) }
            diagram(title: "Charge (key)", width: 112) { KeyDiagram(rows: rows, minimumRows: minimumRows) }
            diagram(title: "Temp.", width: 78) { TempColumns(rows: rows, minimumRows: minimumRows) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func diagram<C: View>(title: String, width: CGFloat?, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: DS.S.xs) {
            Text(title)
                .font(DS.F.micro)
                .foregroundStyle(DS.C.textTertiary)
                .lineLimit(1)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DS.C.raised)
                .clipShape(RoundedRectangle(cornerRadius: DS.radiusSmall))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusSmall)
                    .strokeBorder(DS.C.border, lineWidth: 1))
        }
        .frame(width: width, alignment: .leading)
        .frame(maxWidth: width == nil ? .infinity : nil, maxHeight: .infinity)
    }
}

/// Shared row geometry, so every diagram lines up minute for minute.
private func rowHeight(_ count: Int, _ minimum: Int, _ height: CGFloat) -> CGFloat {
    max(height / CGFloat(max(count, minimum)), 0.6)
}

/// The Wasserfalldiagramm.
///
/// A time-by-cell heatmap, not a bar chart: one row per minute, cells C1 to
/// C23 left to right. Green means charged; the green darkens toward black as
/// the cell depletes. A healthy pack is an even green field, so a weak cell
/// stands out as a dark vertical streak and a collapsing one as a streak that
/// darkens fast near the end.
struct Waterfall: View {
    let rows: [MinuteRow]
    var minimumRows: Int = 120

    var body: some View {
        Canvas { ctx, size in
            let rowH = rowHeight(rows.count, minimumRows, size.height)
            let cellW = size.width / 23
            for (r, row) in rows.enumerated() {
                let y = CGFloat(r) * rowH
                for (c, percent) in row.cellPercents.enumerated() where c < 23 {
                    let rect = CGRect(x: CGFloat(c) * cellW, y: y,
                                      width: cellW + 0.5, height: rowH + 0.5)
                    ctx.fill(Path(rect), with: .color(VendorRamp.cellColor(percent: percent)))
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// The Akku-Status column beside the waterfall.
///
/// Green means the pack is acceptable to the Segway; red means it is not, for
/// any of the reasons the vendor lists — a dead cell, voltage too low, or
/// failed electronics. Which field actually carries this is not decoded, so
/// it is derived from the per-cell fault flags and labelled as derived.
struct StatusColumn: View {
    let rows: [MinuteRow]
    var minimumRows: Int = 120

    var body: some View {
        Canvas { ctx, size in
            let rowH = rowHeight(rows.count, minimumRows, size.height)
            for (r, row) in rows.enumerated() {
                let rect = CGRect(x: 0, y: CGFloat(r) * rowH, width: size.width, height: rowH + 0.5)
                ctx.fill(Path(rect), with: .color(row.statusOK ? Color(hex: 0x05FE00) : Color(hex: 0xFF0000)))
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// The Ah-Diagramm: amp-hours drawn, one bar per minute, growing rightward
/// as the run goes down the page.
struct AhDiagram: View {
    let rows: [MinuteRow]
    var minimumRows: Int = 120
    /// The original's axis runs 0 to 7 Ah.
    private let maxAh = 7.0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0...7, id: \.self) { i in
                    Text("\(i)")
                        .font(.system(size: 7))
                        .foregroundStyle(DS.C.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            Canvas { ctx, size in
                let rowH = rowHeight(rows.count, minimumRows, size.height)
                for (r, row) in rows.enumerated() {
                    let w = size.width * CGFloat(min(row.ah / maxAh, 1))
                    let rect = CGRect(x: 0, y: CGFloat(r) * rowH, width: w, height: rowH + 0.5)
                    ctx.fill(Path(rect), with: .color(Color(hex: 0x05FE00)))
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// The Ladeanzeige (Key) diagram: the eight bars the Segway's own key shows,
/// one row per minute.
///
/// The value is not transmitted — three hours of capture contain no field
/// that steps like a staircase in 0…8. The original computes it from state of
/// charge, and so does this, from the pack's own reported charge against its
/// rated capacity. The SL02 only reports that while it is engaged, so during
/// a plain discharge this diagram stays empty and says so rather than being
/// filled from an invented scale.
struct KeyDiagram: View {
    let rows: [MinuteRow]
    var minimumRows: Int = 120

    private var hasData: Bool { rows.contains { $0.keyLevel != nil } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0...8, id: \.self) { i in
                    Text("\(i)")
                        .font(.system(size: 7))
                        .foregroundStyle(DS.C.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            ZStack {
                Canvas { ctx, size in
                    let rowH = rowHeight(rows.count, minimumRows, size.height)
                    for (r, row) in rows.enumerated() {
                        guard let key = row.keyLevel else { continue }
                        let w = size.width * CGFloat(Double(key) / 8)
                        let rect = CGRect(x: 0, y: CGFloat(r) * rowH, width: w, height: rowH + 0.5)
                        ctx.fill(Path(rect), with: .color(Color(hex: 0x05FE00)))
                    }
                }
                if !hasData {
                    Text("not reported\nduring discharge")
                        .font(DS.F.micro)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(DS.C.textTertiary)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// The Temperatur im Akku diagram: five columns, T1 to T4 then TS, coloured
/// on the vendor's own 10–50 °C ramp, one row per minute.
struct TempColumns: View {
    let rows: [MinuteRow]
    var minimumRows: Int = 120

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(["T1", "T2", "T3", "T4", "TS"], id: \.self) { t in
                    Text(t)
                        .font(.system(size: 7))
                        .foregroundStyle(DS.C.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            Canvas { ctx, size in
                let rowH = rowHeight(rows.count, minimumRows, size.height)
                let colW = size.width / 5
                for (r, row) in rows.enumerated() {
                    for (c, t) in row.tempsCelsius.enumerated() where c < 5 {
                        let rect = CGRect(x: CGFloat(c) * colW + 1, y: CGFloat(r) * rowH,
                                          width: colW - 2, height: rowH + 0.5)
                        ctx.fill(Path(rect), with: .color(VendorRamp.tempColor(celsius: t)))
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// The pack drawn from above (IDEAS N4, 2026-10-19): the case, its connector,
/// all 23 cells coloured by what was read, and the four temperature sensors.
/// White = within 50 mV of the median, orange = more than 50 mV under it,
/// red = under the cell floor or flagged by the BMS. Measurements only.
struct BatteryDiagram: View {
    /// T1–T4 in degrees, and their raw values, in sensor order.
    let tempsCelsius: [Double]
    let tempsRaw: [Int]
    /// The BMS's valid flag per sensor (fields 65-68). A sensor flagged 0
    /// reads nonsense (2026-10-20, damaged BMS: 40.7, 38.9, 0.3 °C in a
    /// 20 °C room), so its number is not shown.
    var tempsValid: [Bool] = []
    var cells: [Double] = []
    var faults: [Bool] = []

    private var median: Double? { let s = cells.sorted(); return s.isEmpty ? nil : s[s.count / 2] }

    private enum CellState { case ok, low, bad, none }
    private func state(_ i: Int) -> CellState {
        guard i < cells.count else { return .none }
        if (i < faults.count && faults[i]) || (cells[i] > 0 && cells[i] < DeviceController.cellFloorVolts) { return .bad }
        if let m = median, (cells[i] - m) * 1000 < -50 { return .low }
        return .ok
    }

    private var summary: String {
        guard !cells.isEmpty, let m = median else { return "cells: waiting for R2" }
        let bad = cells.indices.filter { state($0) == .bad }
        let low = cells.indices.filter { state($0) == .low }
        if bad.isEmpty && low.isEmpty { return "all \(cells.count) cells within 50 mV of \(String(format: "%.2f V", m))" }
        let n = { (l: [Int]) in l.prefix(4).map { String(format: "C%02d", $0 + 1) }.joined(separator: " ") }
        if !bad.isEmpty { return "\(n(bad)) flagged or under \(String(format: "%.1f", DeviceController.cellFloorVolts)) V" }
        return "\(n(low)) more than 50 mV under the median"
    }

    var body: some View {
        VStack(spacing: 10) {
            // the case: one outline, a small connector tab, 23 flat cells
            VStack(spacing: 5) {
                cellRow(0..<12)
                cellRow(12..<23)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(DS.C.raised))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DS.C.border, lineWidth: 1.5))
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: 2).fill(DS.C.border).frame(width: 30, height: 6).offset(y: -4)
            }
            HStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { k in
                    temp(k).frame(maxWidth: .infinity)
                }
            }
            if tempsValid.contains(false) {
                Text("\(tempsValid.filter { !$0 }.count) of 4 temperature sensors reported not valid by the BMS")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(DS.C.accent)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Text(summary)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(cells.indices.contains { state($0) != .ok } ? DS.C.accent : DS.C.textTertiary)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func cellRow(_ r: Range<Int>) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(r), id: \.self) { i in
                RoundedRectangle(cornerRadius: 3)
                    .fill(fill(state(i)))
                    .frame(maxWidth: .infinity)
                    .frame(height: 20)
                    .help(i < cells.count ? String(format: "C%02d  %.2f V", i + 1, cells[i]) : "C\(i + 1)")
            }
            if r.count < 12 { Color.clear.frame(maxWidth: .infinity).frame(height: 20) }
        }
    }

    private func fill(_ s: CellState) -> Color {
        switch s {
        case .ok: return DS.C.ok.opacity(0.75)
        case .low: return DS.C.accent
        case .bad: return DS.C.alarm
        case .none: return DS.C.hairline
        }
    }

    private func temp(_ i: Int) -> some View {
        let invalid = i < tempsValid.count && !tempsValid[i]
        let t = i < tempsCelsius.count && !invalid ? tempsCelsius[i] : nil
        let raw = i < tempsRaw.count ? tempsRaw[i] : nil
        let hot = (t ?? 0) >= 40
        return HStack(spacing: 4) {
            Text("T\(i + 1)").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(DS.C.textTertiary)
            Text(t.map { String(format: "%.1f°", $0) } ?? "—")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(invalid ? DS.C.textTertiary : (hot ? ((t ?? 0) >= 50 ? DS.C.alarm : DS.C.accent) : DS.C.text))
                .lineLimit(1).fixedSize()
        }
        .help((["left outer", "left middle", "right middle", "right outer"][i]) + (invalid ? ", sensor not valid (BMS flag 0)" : "") + (raw.map { ", raw \($0)" } ?? ""))
    }
}

/// The two vendor reference discharge curves, from the files that ship with
/// the original.
///
/// Both are one voltage per line with a German decimal comma, sampled once a
/// second. That sampling rate is not an assumption — it is what makes the
/// vendor's stated capacities reconcile: Referenzakku1's 9,499 readings are
/// 2.64 h, and 2 A over 2.64 h is 5.28 Ah against a stated 5.29 Ah.
@MainActor
final class ReferenceCurves: ObservableObject {

    static let shared = ReferenceCurves()

    /// A 2008 pack, 5.29 Ah. Drawn yellow in the original.
    @Published private(set) var curve1: [(x: Double, v: Double)] = []
    /// A 2010 pack, 5.53 Ah. Drawn red in the original.
    @Published private(set) var curve2: [(x: Double, v: Double)] = []
    /// Raw voltages, for anything that needs the series rather than the plot.
    @Published private(set) var raw1: [Double] = []

    static let curve1Label = "Reference 5.2 Ah (2008 pack, 5.29 Ah)"
    static let curve2Label = "Reference 5.6 Ah (2010 pack, 5.53 Ah)"
    static let curve1Color = Color(hex: 0xF2E205)
    static let curve2Color = Color(hex: 0xF2726F)

    private var started = false

    /// Reads and parses both curves off the main thread, once.
    ///
    /// These used to be lazy `static let`s read straight from the bundle. A
    /// lazy static is initialised at first touch, and the first touch was
    /// inside a view body — so nineteen thousand lines were parsed, and a file
    /// was opened, while SwiftUI was building the window. When that open
    /// stalled, the window never finished being built and the app ran with no
    /// interface at all.
    ///
    /// This is the second time that exact mistake showed up in this codebase.
    /// The rule it breaks is simple enough to state: no file system, and no
    /// bulk parsing, on the main thread — and never at all from an initialiser
    /// or a lazy global that a view body might be the first to touch.
    func loadIfNeeded() {
        guard !started else { return }
        started = true
        Task.detached(priority: .utility) {
            let one = Self.load("Referenzakku1")
            let two = Self.load("Referenzakku2")
            await MainActor.run {
                self.raw1 = one
                self.curve1 = Self.plot(one)
                self.curve2 = Self.plot(two)
            }
        }
    }

    /// One reading per second, thinned for drawing and converted to minutes.
    /// Thins a reference file down to something a chart can redraw.
    ///
    /// The vendor's files hold about 9,500 samples each, one per second across
    /// a full discharge. A stride of ten still left ~950 marks per curve, and
    /// both are drawn on every chart update — about 1,900 marks before the
    /// live run contributes a single point. Together with the run's own
    /// samples that reached roughly 4,300 SwiftUI marks rebuilt every second,
    /// and the app became unresponsive enough that button presses were
    /// dropped: it took repeated clicks to start a discharge.
    ///
    /// Three hundred points is more than a chart a thousand pixels wide can
    /// resolve, and the curve is smooth, so nothing visible is lost. The whole
    /// series is still read and kept — only the drawing is thinned.
    private static func plot(_ curve: [Double]) -> [(x: Double, v: Double)] {
        let target = 300
        guard curve.count > target else {
            return curve.indices.map { (Double($0) / 60, curve[$0]) }
        }
        let step = max(1, curve.count / target)
        return stride(from: 0, to: curve.count, by: step).map { (Double($0) / 60, curve[$0]) }
    }

    /// Reads one curve file. Not main-actor isolated: the replay device also
    /// needs the raw series, and it reads it on the serial queue.
    nonisolated static func load(_ name: String) -> [Double] {
        guard let text = AppResources.text(name, "TXT", encoding: .isoLatin1) else { return [] }
        return text.components(separatedBy: .newlines).compactMap {
            Double($0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        }
    }
}

/// The battery photo, decoded once off the main thread.
@MainActor
final class BatteryPhoto: ObservableObject {
    static let shared = BatteryPhoto()
    @Published private(set) var image: NSImage?
    private var started = false

    func loadIfNeeded() {
        guard !started else { return }
        started = true
        Task.detached(priority: .utility) {
            guard let data = AppResources.data("Akku_Bild", "jpg"),
                  let image = NSImage(data: data) else { return }
            await MainActor.run { self.image = image }
        }
    }
}
