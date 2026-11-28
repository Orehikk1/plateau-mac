import SwiftUI

/// The Tabelle page: the recorded run as numbers rather than colour.
///
/// The original has this tab but no published screenshot of it exists, so
/// this is not a reproduction of its layout — it is the same data the
/// diagrams are drawn from, in the form the diagrams hide. That distinction
/// is stated here rather than left for someone to discover.
struct TableScreen: View {
    @ObservedObject var device: DeviceController
    @ObservedObject var session: TestSession

    @State private var selection: MinuteRow.ID?
    @ObservedObject private var library = BatteryLibrary.shared

    /// The last saved test with minute data, shown while nothing is recording.
    private var lastSaved: StoredTest? {
        library.tests.filter { !$0.wasReplay && !$0.minutes.isEmpty }.max { $0.startedAt < $1.startedAt }
    }

    /// Sensors (1-4) the BMS flagged not valid in the saved test: shown as a dash.
    private var notValid: Set<Int> {
        session.rows.isEmpty ? Set(lastSaved?.tempSensorsNotValid ?? []) : []
    }

    private var rows: [MinuteRow] {
        if !session.rows.isEmpty { return session.rows }
        guard let t = lastSaved else { return [] }
        return t.minutes.map { MinuteRow(minute: $0.minute, cellPercents: $0.cellPercents, statusOK: $0.statusOK,
                                         ah: $0.ah, keyLevel: $0.keyLevel, tempsCelsius: $0.tempsCelsius) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.S.md) {
            if rows.isEmpty {
                Panel(title: "") {
                    VStack(alignment: .leading, spacing: DS.S.sm) {
                        Text("Nothing recorded yet.")
                            .font(DS.F.body)
                            .foregroundStyle(DS.C.textSecondary)
                        Text("Rows appear once a discharge is running and the pack started above the \(Int(session.recordGateVolts)) V gate.")
                            .font(DS.F.micro)
                            .foregroundStyle(DS.C.textTertiary)
                    }
                }
                Spacer()
            } else {
                Panel(title: "Minute by minute", plate: "30", mark: DS.C.markRecord,
                      accessory: "\(rows.count) minutes", fills: true, contentFills: true) {
                VStack(alignment: .leading, spacing: DS.S.sm) {
                HStack(spacing: DS.S.sm) {
                    Text("One row per minute, the same rows every diagram on the report page is drawn from.")
                        .font(DS.F.micro)
                        .foregroundStyle(DS.C.textTertiary)
                    Spacer()
                    if session.rows.isEmpty, let t = lastSaved {
                        Text("LAST SAVED TEST · \(t.serial.isEmpty ? "unknown" : t.serial) · \(t.dateText)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(DS.C.accent, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                Table(rows, selection: $selection) {
                    TableColumn("Min") { r in
                        Text(String(r.minute)).font(DS.F.value).monospacedDigit()
                    }
                    .width(48)
                    TableColumn("Ah") { r in
                        Text(String(format: "%.3f", r.ah)).font(DS.F.value).monospacedDigit()
                    }
                    .width(70)
                    TableColumn("Status") { r in
                        Text(r.statusOK ? "OK" : "RED")
                            .font(DS.F.value)
                            .foregroundStyle(r.statusOK ? DS.C.ok : DS.C.alarm)
                    }
                    .width(60)
                    TableColumn("Key") { r in
                        Text(r.keyLevel.map(String.init) ?? unknownValue)
                            .font(DS.F.value).monospacedDigit()
                    }
                    .width(48)
                    TableColumn("Cell min") { r in
                        Text(cellText(r, transform: { $0.min() })).font(DS.F.value).monospacedDigit()
                    }
                    .width(80)
                    TableColumn("Cell max") { r in
                        Text(cellText(r, transform: { $0.max() })).font(DS.F.value).monospacedDigit()
                    }
                    .width(80)
                    TableColumn("Spread") { r in
                        Text(spreadText(r)).font(DS.F.value).monospacedDigit()
                    }
                    .width(80)
                    TableColumn("T1…T4 · TS (°C)") { r in
                        Text(r.tempsCelsius.isEmpty
                             ? unknownValue
                             : r.tempsCelsius.enumerated().map { i, v in
                                   i < 4 && notValid.contains(i + 1) ? "—" : String(format: "%.1f", v)
                               }.joined(separator: "  "))
                            .font(DS.F.value).monospacedDigit()
                    }
                }
                .font(DS.F.body)
                .scrollContentBackground(.hidden)
                .frame(maxHeight: .infinity)
                }
                }
            }

            Panel(title: "Cycles") {
                VStack(alignment: .leading, spacing: DS.S.sm) {
                    HStack(spacing: DS.S.lg) {
                        Text("Cycle").font(DS.F.label).foregroundStyle(DS.C.textSecondary).frame(width: 50, alignment: .leading)
                        Text("Ah").font(DS.F.label).foregroundStyle(DS.C.textSecondary).frame(width: 70, alignment: .leading)
                        Text("Time").font(DS.F.label).foregroundStyle(DS.C.textSecondary).frame(width: 90, alignment: .leading)
                        Text("Date").font(DS.F.label).foregroundStyle(DS.C.textSecondary)
                        Spacer()
                    }
                    Divider().overlay(DS.C.hairline)
                    Text("Empty — cycle mode is not running. See the Control page for why.")
                        .font(DS.F.micro)
                        .foregroundStyle(DS.C.textTertiary)
                }
            }
        }
        .padding(DS.S.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pageBackground()
    }

    /// Rows hold percentages on the vendor's scale, where 100 % is 4.0 V.
    private func volts(_ percent: Double) -> Double { percent / 100 * 4.0 }

    private func cellText(_ r: MinuteRow, transform: ([Double]) -> Double?) -> String {
        guard let p = transform(r.cellPercents) else { return unknownValue }
        return String(format: "%.2f V", volts(p))
    }

    private func spreadText(_ r: MinuteRow) -> String {
        guard let lo = r.cellPercents.min(), let hi = r.cellPercents.max() else { return unknownValue }
        return String(format: "%.3f V", volts(hi) - volts(lo))
    }
}
