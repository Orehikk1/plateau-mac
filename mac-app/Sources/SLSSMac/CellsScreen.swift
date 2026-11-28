import SwiftUI

/// The whole pack as numbers, on one screen, Plateau style (2026-10-19).
///
/// Left: the 23 cells as tiles, each with its voltage, a fill bar on the
/// 2.0-3.6 V range and its distance from the median in millivolts, so the
/// odd cell stands out without reading every number. Right: one column with
/// everything else in a fixed order: pack, BMS, temperatures, charger.
/// Measurements only; nothing here tells anyone what to do.
struct CellsScreen: View {
    @ObservedObject var device: DeviceController

    private var cells: [Double] { device.r2?.cellsVolts ?? [] }
    private var median: Double? {
        let s = cells.sorted(); return s.isEmpty ? nil : s[s.count / 2]
    }

    var body: some View {
        HStack(alignment: .top, spacing: P.gap) {
            grid
            side.frame(width: 300)
        }
        .padding(P.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(P.body)
    }

    // MARK: Grid

    private var grid: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("23 CELLS · VOLTS · mV FROM THE MEDIAN")).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.dim)
                Spacer()
                if let m = median { Text(String(format: "median %.2f V", m)).font(.system(size: 11, design: .monospaced)).foregroundStyle(P.dim) }
            }
            if cells.isEmpty {
                Text(tr("Waiting for the first cell read (about 20 s after connecting)."))
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(P.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                    ForEach(cells.indices, id: \.self) { i in tile(i) }
                }
                Spacer(minLength: 0)
                codes
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(P.display)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func tile(_ i: Int) -> some View {
        let v = cells[i]
        let dev = median.map { (v - $0) * 1000 } ?? 0
        let low = dev < -50
        let faults = device.r2?.cellFaults ?? []
        let fault = i < faults.count ? faults[i] : false
        let tone: Color = fault || v < DeviceController.cellFloorVolts ? P.alarm : (low ? P.orange : P.dot)
        let fill = min(1, max(0, (v - 2.0) / 1.6))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(String(format: "C%02d", i + 1)).font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(P.dim)
                Spacer()
                if fault { Text(tr("FLAG")).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(P.alarm) }
            }
            Text(String(format: "%.2f", v)).font(.system(size: 26, weight: .semibold, design: .monospaced)).foregroundStyle(tone)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(tone).frame(width: g.size.width * fill)
                }
            }
            .frame(height: 5)
            Text(String(format: "%+.0f mV", dev)).font(.system(size: 11, design: .monospaced)).foregroundStyle(low ? P.orange : P.dim)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(low || fault ? 0.07 : 0.035)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(low ? P.orange.opacity(0.6) : Color.clear, lineWidth: 1))
    }

    // MARK: Observation codes (IDEAS M7)

    struct Code: Hashable { let code: String; let level: Int; let text: String }   // level 0 info, 1 watch, 2 alarm

    /// Measurements in short coded lines, like error codes on a device.
    /// Each states what was read; none says what to do (owner's rule).
    private var observations: [Code] {
        guard !cells.isEmpty, let m = median else { return [] }
        var out: [Code] = []
        let faults = device.r2?.cellFaults ?? []
        for (i, v) in cells.enumerated() {
            let d = (v - m) * 1000
            if v > 0 && v < DeviceController.cellFloorVolts { out.append(Code(code: "C-03", level: 2, text: String(format: "C%02d at %.2f V, under the %.1f V floor.", i + 1, v, DeviceController.cellFloorVolts))) }
            else if v > 0 && v < 2.8 { out.append(Code(code: "C-02", level: 1, text: String(format: "C%02d at %.2f V, under 2.8 V.", i + 1, v))) }
            else if d < -50 { out.append(Code(code: "C-01", level: 1, text: String(format: "C%02d is %.0f mV under the median (%.2f V against %.2f V).", i + 1, -d, v, m))) }
            if i < faults.count, faults[i] { out.append(Code(code: "F-01", level: 2, text: String(format: "C%02d: the BMS cell flag reports a fault.", i + 1))) }
        }
        if let lo = cells.min(), let hi = cells.max(), hi - lo >= 0.10 {
            out.append(Code(code: "S-01", level: 1, text: String(format: "Spread %.2f V between the highest and lowest cell.", hi - lo)))
        }
        if let r2 = device.r2, r2.bmsFault {
            out.append(Code(code: "B-01", level: 2, text: "The BMS fault fields are not zero (status red): \(r2.bmsFaultValues.map(String.init).joined(separator: ", "))."))
        }
        let temps = device.r2?.tempsCelsius ?? []
        for (i, t) in temps.enumerated() where t >= 45 {
            out.append(Code(code: "T-01", level: t >= 55 ? 2 : 1, text: String(format: "T%d at %.1f °C.", i + 1, t)))
        }
        if let lo = temps.min(), let hi = temps.max(), hi - lo >= 8 {
            out.append(Code(code: "T-02", level: 0, text: String(format: "Pack sensors differ by %.1f °C (%.1f to %.1f °C).", hi - lo, lo, hi)))
        }
        return out
    }

    private var codes: some View {
        let list = observations
        return VStack(alignment: .leading, spacing: 6) {
            Text(tr("OBSERVATIONS")).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.dim)
            if list.isEmpty {
                Text(tr("OK-00  Nothing outside the usual ranges in this reading.")).font(.system(size: 12, design: .monospaced)).foregroundStyle(P.dot)
            }
            ForEach(list, id: \.self) { c in
                HStack(alignment: .top, spacing: 10) {
                    Text(c.code).font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(c.level == 2 ? P.alarm : (c.level == 1 ? P.orange : P.dim))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    Text(c.text).font(.system(size: 12, design: .monospaced)).foregroundStyle(P.dot)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(tr("One reading at rest or under load as it happens; a full test shows more. Measurements only."))
                .font(.system(size: 10)).foregroundStyle(P.dim).padding(.top, 2)
        }
        .padding(.top, 6)
    }

    // MARK: Side

    private var side: some View {
        VStack(spacing: P.gap) {
            card(tr("PACK")) {
                big(device.packVoltage.map { String(format: "%.2f", $0) } ?? "--", "V")
                row(tr("Sum of cells"), device.r2.map { String(format: "%.2f V", $0.packVoltage) } ?? "--")
                row(tr("Lowest"), cells.min().map { String(format: "%.2f V", $0) } ?? "--")
                row(tr("Highest"), cells.max().map { String(format: "%.2f V", $0) } ?? "--")
                row(tr("Spread"), (cells.max().flatMap { mx in cells.min().map { mx - $0 } }).map { String(format: "%.3f V", $0) } ?? "--")
                row(tr("Difference (original)"), device.r2?.vendorDifference.map { String(format: "%.4f V", $0) } ?? "--")
            }
            card(tr("BMS")) {
                row(tr("Status"), device.r2.map { $0.cellsHealthy ? "no fault reported" : "FAULT reported" } ?? "--")
                row(tr("Key bars"), device.r2?.keyBars.map { "\($0) / 8" } ?? "--")
                row(tr("Charge level"), device.r2?.bmsCharge.map { "\(Int((Double($0) / 255 * 100).rounded())) %" } ?? "--")
                row(tr("TS"), device.r2?.systemTempCelsius.map { String(format: "%.1f °C", $0) } ?? "--")
            }
            card(tr("TEMPERATURES")) {
                BatteryDiagram(tempsCelsius: device.r2?.tempsCelsius ?? [], tempsRaw: device.r2?.tempsRaw ?? [], tempsValid: device.r2?.tempSensorValid ?? [],
                               cells: device.r2?.cellsVolts ?? [], faults: device.r2?.cellFaults ?? [])
            }
            card(tr("CHARGER")) {
                row(tr("Mode"), device.r1.map { $0.chargeMode == "2A" ? "2 A" : "0.6 A" } ?? "--")
                row(tr("Engaged"), device.r1.map { $0.chargerEngaged ? "yes" : "no" } ?? "--")
                row(tr("SL02 temp"), device.r1.map { String(format: "%.1f °C", $0.sl02TempCelsius) } ?? "--")
                row(tr("Reanimated"), device.r1.map { $0.reanimationMinutes > 0 ? "yes, \($0.reanimationMinutes) min" : "no" } ?? "--")
            }
            Spacer(minLength: 0)
        }
    }

    private func card<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.mute)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(P.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(P.line))
    }

    private func big(_ v: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(v).font(.system(size: 34, weight: .semibold, design: .monospaced)).foregroundStyle(P.ink)
            Text(unit).font(.system(size: 14, design: .monospaced)).foregroundStyle(P.mute)
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundStyle(P.mute); Spacer(); Text(v).foregroundStyle(P.ink) }
            .font(.system(size: 12, design: .monospaced))
    }
}
