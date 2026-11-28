import SwiftUI
import Charts
import AppKit

/// The Protokoll page: the printable result of a finished test.
///
/// Laid out the way the vendor lays it out, because the sheet is the product
/// and people compare them across packs and across years. Curve on top with
/// both reference packs, the minute diagrams and the battery identity below,
/// and the capacity result in its own well on the right.
struct ReportScreen: View {
    @ObservedObject var device: DeviceController
    @ObservedObject var session: TestSession
    @ObservedObject private var references = ReferenceCurves.shared

    var body: some View {
        HStack(alignment: .top, spacing: DS.S.sm) {
            mainColumn
            resultRail.frame(width: 290)
        }
        .padding(DS.S.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageBackground()
        .onAppear { references.loadIfNeeded() }
    }

    // MARK: Main column

    private var mainColumn: some View {
        VStack(spacing: DS.S.sm) {
            curvePanel
            diagramPanel
            bottomStrip.frame(height: 190)
        }
    }

    private var curvePanel: some View {
        Panel(title: "Battery performance test", plate: "20", mark: DS.C.markMeasure, fills: true, contentFills: true) {
            Chart {
                ForEach(references.curve1, id: \.x) { p in
                    LineMark(x: .value("Minutes", p.x), y: .value("V", p.v),
                             series: .value("s", "ref1"))
                        .foregroundStyle(ReferenceCurves.curve1Color)
                }
                ForEach(references.curve2, id: \.x) { p in
                    LineMark(x: .value("Minutes", p.x), y: .value("V", p.v),
                             series: .value("s", "ref2"))
                        .foregroundStyle(ReferenceCurves.curve2Color)
                }
                ForEach(session.smoothedPack, id: \.x) { p in
                    LineMark(x: .value("Minutes", p.x), y: .value("V", p.v),
                             series: .value("s", "pack"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(DS.C.accent)
                }
            }
            .chartYScale(domain: 58...82)
            .chartXAxisLabel("minutes")
            .chartYAxisLabel("V")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity)
    }

    private var diagramPanel: some View {
        Panel(title: "Minute by minute", plate: "21", mark: DS.C.markMeasure,
              accessory: session.rows.isEmpty ? "nothing recorded" : "\(session.rows.count) rows",
              fills: true, contentFills: true) {
            MinuteDiagrams(rows: session.rows)
        }
        .frame(maxHeight: .infinity)
    }

    private var bottomStrip: some View {
        HStack(alignment: .top, spacing: DS.S.sm) {
            identityPanel.frame(width: 300)
            Panel(title: "Battery", plate: "23", mark: DS.C.markMeasure, fills: true, contentFills: true) {
                BatteryDiagram(tempsCelsius: device.r2?.tempsCelsius ?? [], tempsRaw: device.r2?.tempsRaw ?? [], tempsValid: device.r2?.tempSensorValid ?? [],
                               cells: device.r2?.cellsVolts ?? [], faults: device.r2?.cellFaults ?? [])
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Panel(title: "Live cell state", plate: "24", mark: DS.C.markMeasure, fills: true, contentFills: true) {
                CellBars(cells: device.r2?.cellsVolts ?? [],
                         faults: device.r2?.cellFaults ?? [],
                         barHeight: 96)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    // MARK: Result rail

    private var resultRail: some View {
        Panel(title: "Result", plate: "25", mark: DS.C.markRecord, fills: true) {
            VStack(alignment: .leading, spacing: DS.S.md) {

                VStack(alignment: .leading, spacing: 0) {
                    Text("Battery")
                        .font(.system(size: 22, weight: .semibold, design: .monospaced))
                        .foregroundStyle(DS.C.text)
                    Text("performance test")
                        .font(.system(size: 22, weight: .semibold, design: .monospaced))
                        .foregroundStyle(DS.C.text)
                    Text("Plateau · DBC Customs")
                        .font(DS.F.micro)
                        .foregroundStyle(DS.C.textTertiary)
                        .padding(.top, DS.S.xs)
                }

                SectionRule()

                PanelSection(title: "Capacity") {
                    HeadlineValue(
                        label: "",
                        value: session.ahToStatusRed.map { String(format: "%.2f", $0) } ?? unknownValue,
                        unit: "Ah",
                        well: DS.C.headlineWell,
                        font: DS.F.headline
                    )
                    RowReading(label: "Energy",
                               value: session.wattHours.map { String(format: "%.0f Wh", $0) } ?? unknownValue)
                    RowReading(label: "Ah total (to cutoff)",
                               value: session.ahAll.map { String(format: "%.2f Ah", $0) } ?? unknownValue)
                    RowReading(label: "Against 5.2 Ah",
                               value: session.capacityPercent.map { String(format: "%.0f %%", $0) } ?? unknownValue)
                        .help("Every Segway pack is labelled 5.2 Ah, but cells improved: packs up to about 2010 really are 5.2 Ah, and later ones are 5.5 to 5.6 Ah. Over 100 % is normal, not an error.")
                }

                SectionRule()

                PanelSection(title: "Estimated range") {
                    RowReading(label: "Segway i2",
                               value: session.rangeI2.map { "\($0) km" } ?? unknownValue)
                    RowReading(label: "Segway x2",
                               value: session.rangeX2.map { "\($0) km" } ?? unknownValue)
                    Footnote(
                        short: "Manufacturer's standard values. Rough figures.",
                        full: "A 5.2 Ah pack gives 38 km on an i2 at 1.03 bar and 18 km on an x2 at 0.275 bar. Temperature, tyre pressure, rider weight and riding style all move them, and a Segway's range follows the worse of its two packs."
                    )
                    Footnote(
                        short: "x2 uses 18, not the 19 the vendor prints.",
                        full: "Eighteen reproduces every known result exactly — 5.778 Ah shows 20 km, 4.76 Ah shows 16 km — and nineteen reproduces none."
                    )
                }

                SectionRule()

                PanelSection(title: "Export") {
                    Button { exportPDF() } label: { Text("Print report (PDF)…").frame(maxWidth: .infinity) }
                        .buttonStyle(PlateauButtonStyle(prominent: true))
                    Button { exportCSV() } label: { Text("Export CSV…").frame(maxWidth: .infinity) }
                    if session.samples.isEmpty {
                        Text("Nothing recorded yet.")
                            .font(DS.F.micro)
                            .foregroundStyle(DS.C.textTertiary)
                    }
                }

                Spacer(minLength: 0)
            }
        }
    }

    private var identityPanel: some View {
        Panel(title: "Battery data", plate: "22", mark: DS.C.markRecord, fills: true) {
            VStack(alignment: .leading, spacing: DS.S.xs) {
                RowReading(label: "Serial number", value: session.info.serial.isEmpty ? unknownValue : session.info.serial)
                RowReading(label: "Rev.", value: session.info.revision.isEmpty ? unknownValue : session.info.revision)
                RowReading(label: "Year", value: session.info.yearText)
                RowReading(label: "Customer", value: session.info.customer.isEmpty ? unknownValue : session.info.customer)
                RowReading(label: "Tester", value: session.info.tester.isEmpty ? unknownValue : session.info.tester)
                SectionRule()
                RowReading(label: "Duration", value: session.elapsedText)
                RowReading(label: "Date", value: dateText)
            }
        }
    }

    private var dateText: String {
        guard let started = session.startedAt else { return unknownValue }
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy  HH:mm:ss"
        return f.string(from: started)
    }

    // MARK: Export

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "SL-SS-Mac-\(session.info.serial.isEmpty ? "unnamed" : session.info.serial).csv"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? session.csv().write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func exportPDF() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "SL-SS-Mac-report-\(session.info.serial.isEmpty ? "unnamed" : session.info.serial).pdf"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            let renderer = ImageRenderer(content: ReportPrintout(session: session).frame(width: 595))
            renderer.render { _, ctx in
                var box = CGRect(x: 0, y: 0, width: 595, height: 842)
                guard let pdf = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
                pdf.beginPDFPage(nil)
                ctx(pdf)
                pdf.endPDFPage()
                pdf.closePDF()
            }
        }
    }
}

/// The printed sheet. Always light on white, whatever the screen appearance,
/// because it is going on paper or into a customer's inbox.
struct ReportPrintout: View {
    @ObservedObject var session: TestSession

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Battery performance test").font(.system(size: 20, weight: .semibold))
                    Text("Segway PT battery pack").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("DBC Customs").font(.system(size: 12, weight: .semibold))
                    Text("Plateau").font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
            Divider()

            grid([
                ("Serial number", value(session.info.serial)),
                ("Revision", value(session.info.revision)),
                ("Year of manufacture", session.info.yearText),
                ("Customer", value(session.info.customer)),
                ("Tester", value(session.info.tester)),
                ("Duration", session.elapsedText),
            ])

            Divider()

            if let ah = session.ahToStatusRed {
                Text(String(format: "Capacity  %.2f Ah", ah))
                    .font(.system(size: 18, weight: .semibold))
                grid([
                    ("Energy", session.wattHours.map { String(format: "%.0f Wh", $0) } ?? "—"),
                    ("Ah total to cutoff", session.ahAll.map { String(format: "%.2f Ah", $0) } ?? "—"),
                    ("Against a 5.2 Ah pack", session.capacityPercent.map { String(format: "%.0f %%", $0) } ?? "—"),
                    ("Estimated range, Segway i2", session.rangeI2.map { "\($0) km" } ?? "—"),
                    ("Estimated range, Segway x2", session.rangeX2.map { "\($0) km" } ?? "—"),
                    ("Minutes recorded", String(session.rows.count)),
                ])
                Text("""
                    Capacity is the constant 2 A discharge current integrated over the elapsed time. Range figures use the \
                    manufacturer's standard values and are rough: temperature, tyre pressure, rider weight and riding style all move them, \
                    and a Segway's range follows the worse of its two packs.
                    """)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            } else {
                Text("No test recorded.").font(.system(size: 12))
            }

            Spacer()

            Divider()
            Text("""
                Measured with Plateau by DBC Customs, on Robert Pukshofer's SL02 charger and SS01 electronic load. \
                SL01/SL02, SS01 and the original SL-SS-GUI are the work of Robert Pukshofer, Graz, Austria — pukshofer.com. \
                Segway is a trademark of Segway Inc., used here only to describe the hardware tested.
                """)
                .font(.system(size: 8))
                .foregroundStyle(.secondary)
        }
        .padding(36)
        .frame(width: 595, height: 842, alignment: .topLeading)
        .background(Color.white)
        .foregroundStyle(Color.black)
    }

    private func value(_ s: String) -> String { s.isEmpty ? "—" : s }

    private func grid(_ pairs: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(pairs, id: \.0) { pair in
                HStack {
                    Text(pair.0).font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Text(pair.1).font(.system(size: 11, weight: .medium, design: .monospaced))
                }
            }
        }
    }
}
