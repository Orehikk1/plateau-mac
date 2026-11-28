import SwiftUI
import Charts

/// The Entladen page — the one an operator actually watches during a test.
///
/// Two zones stacked in the main column, with the load's own controls in a
/// full-height rail down the right, the way the original runs them down the
/// right of Entladen:
///
///     ┌ curve ─────────────────────────────────┬ load    ┐
///     │                                        │ cutoff  │
///     ├ diagrams ──────────────────────────────┤ superv. │
///     │                                        │ temp    │
///     ├ identity │ totals │ battery │ cells ───┤ status  │
///     └────────────────────────────────────────┴─────────┘
///
/// The curve and the diagram block share the vertical space that is left after
/// the fixed bottom strip, so the window is full at any size and the diagrams
/// grow instead of sitting in a large empty box.
struct DischargeScreen: View {
    @ObservedObject var device: DeviceController
    @ObservedObject var session: TestSession
    @ObservedObject private var references = ReferenceCurves.shared

    /// Whether the two vendor reference curves are drawn.
    ///
    /// `@AppStorage`, not `@State`. `RootView` builds a fresh `DischargeScreen`
    /// every time the page changes, so `@State` was reinitialised on every tab
    /// switch and the operator's choice was silently discarded — turn it off,
    /// go to Report, come back, and it is on again. A preference that will not
    /// stay put reads as the app fighting you.
    @AppStorage("showsReferences") private var showsReferences = true
    /// Colour the live cell bars by deviation from the pack median rather than
    /// by the vendor's absolute ramp. Persisted for the same reason.
    @AppStorage("showsDeviation") private var showsDeviation = false

    var body: some View {
        HStack(alignment: .top, spacing: DS.S.sm) {
            mainColumn
            loadRail.frame(width: 260)
        }
        .padding(DS.S.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageBackground()
        .onAppear { references.loadIfNeeded() }
    }

    // MARK: Main column

    private var mainColumn: some View {
        VStack(spacing: DS.S.sm) {
            if let banner = activeBanner {
                banner
            }
            // Curve and cells share the flexible height, on one timeline
            // (owner + repairer 23 Oct); minute-by-minute is smaller.
            curvePanel
            if !UserDefaults.standard.bool(forKey: "hideCellsChart") { cellsPanel }   // dev flag for CPU checks
            diagramPanel.frame(height: 210)
            bottomStrip.frame(height: 190)
        }
    }

    @ViewBuilder
    private var activeBanner: (some View)? {
        if let reason = device.stopReason {
            Banner(text: reason, tone: DS.C.warning)
        } else if session.joinedInProgress {
            Banner(text: "Not recording: this discharge was already running when the app started, so how much of it was missed is unknown. Stop the load and start it again to measure a run end to end.",
                   tone: DS.C.warning)
        } else if let v = session.gateBlockedAt {
            Banner(text: String(format: "Not recording: the pack rested at %.1f V, below the %.0f V gate. The hardware is still discharging — this run just is not a comparable capacity measurement.", v, session.recordGateVolts),
                   tone: DS.C.warning)
        } else if let error = device.lastError {
            Banner(text: error, tone: DS.C.alarm)
        } else {
            nil as EmptyView?
        }
    }

    /// How far the time axis reaches.
    ///
    /// The reference curves are complete runs of about 170 minutes. Letting
    /// the axis span them from the outset squashes a run that is four minutes
    /// old into the leftmost two per cent of the chart, where the operator
    /// cannot see the thing they are actually watching. It looks like the app
    /// has already drawn the whole test.
    ///
    /// So the window follows the run — half an hour to begin with, then
    /// growing with a margin ahead of the live trace — and stops growing once
    /// it covers the references, at which point the comparison is on equal
    /// footing again. Zooming, not truncating: the references are still drawn,
    /// just over the window in view.
    private var xAxisMinutes: Double {
        let referenceEnd = max(references.curve1.last?.x ?? 0, references.curve2.last?.x ?? 0)
        let live = session.samples.last?.minutes ?? 0
        guard live > 0 else { return showsReferences ? max(referenceEnd, 30) : 30 }
        let wanted = max(30, live * 1.3)
        return showsReferences ? min(max(wanted, 30), max(referenceEnd, wanted)) : wanted
    }

    private var curvePanel: some View {
        Panel(title: "Discharge curve", plate: "10", mark: DS.C.markMeasure,
              accessory: session.isRecording ? "recording · minute \(session.rows.count)" : "idle",
              accessoryColor: session.isRecording ? DS.C.ok : DS.C.textTertiary,
              fills: true, contentFills: true) {
            let pack = session.smoothedPack
            let low = min(58, ((pack.map(\.v).min() ?? 58) - 2).rounded(.down))
            VStack(alignment: .leading, spacing: DS.S.xs) {
                Chart {
                    if showsReferences {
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
                    }
                    ForEach(pack, id: \.x) { p in
                        LineMark(x: .value("Minutes", p.x), y: .value("V", p.v),
                                 series: .value("s", "pack"))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(DS.C.accent)
                    }
                    // Where the first cell left the others, on the curve too.
                    if let o = cellOnset, let v = o.packVolts {
                        RuleMark(x: .value("Minutes", o.minute))
                            .foregroundStyle(DS.C.accent.opacity(0.7))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        PointMark(x: .value("Minutes", o.minute), y: .value("V", v))
                            .foregroundStyle(DS.C.accent)
                            .symbolSize(70)
                            .annotation(position: .topLeading, spacing: 4) {
                                Text(String(format: "C%02d · %.1f V", o.cell + 1, v))
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(DS.C.accent)
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(DS.C.panel.opacity(0.92), in: RoundedRectangle(cornerRadius: 4))
                            }
                    }
                }
                .chartYScale(domain: low...82)
                .chartXScale(domain: 0...xAxisMinutes)
                // References run past the window: keep every line inside the
                // plot, not over the volt labels (owner screenshot 23 Oct).
                .chartPlotStyle { $0.clipped() }
                .chartXAxisLabel("minutes")
                // Same label width as the cell chart below: both plots line up.
                .chartYAxis { AlignedAxis.marks(values: Array(stride(from: (low / 5).rounded(.up) * 5, through: 80, by: 5)),
                                                format: { String(format: "%.0f V", $0) }) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: DS.S.lg) {
                    legendKey(DS.C.accent, "This pack")
                    legendKey(ReferenceCurves.curve1Color, ReferenceCurves.curve1Label)
                    legendKey(ReferenceCurves.curve2Color, ReferenceCurves.curve2Label)
                    Spacer(minLength: 0)
                    Toggle("References", isOn: $showsReferences)
                        .toggleStyle(.checkbox)
                        .font(DS.F.body)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var cellOnset: LiveCellChart.Onset? { LiveCellChart.onset(session.samples) }

    /// Each cell against the median, live, on the curve's timeline (N66).
    private var cellsPanel: some View {
        let o = cellOnset
        return Panel(title: tr("Each cell against the median"), plate: "16", mark: DS.C.markMeasure,
                     accessory: o.map { String(format: tr("C%02d left the others at %@"), $0.cell + 1, $0.packVolts.map { String(format: "%.1f V", $0) } ?? "--") }
                        ?? (session.samples.isEmpty ? tr("waiting for the test") : tr("all cells together")),
                     accessoryColor: o == nil ? DS.C.textTertiary : DS.C.accent,
                     fills: true, contentFills: true) {
            LiveCellChart(samples: session.samples, xMax: xAxisMinutes)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity)
    }

    private var diagramPanel: some View {
        Panel(title: "Minute by minute", plate: "11", mark: DS.C.markMeasure,
              accessory: session.rows.isEmpty ? "waiting for the first minute" : "\(session.rows.count) rows",
              fills: true, contentFills: true) {
            MinuteDiagrams(rows: session.rows)
                .overlay {
                    if session.rows.isEmpty {
                        Text("One column per minute appears here once a test runs: cells, Ah, key level, temperatures.")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(DS.C.textTertiary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                            .allowsHitTesting(false)
                    }
                }
        }
        .frame(maxHeight: .infinity)
    }

    private var bottomStrip: some View {
        HStack(alignment: .top, spacing: DS.S.sm) {
            identityPanel.frame(width: 260)
            totalsPanel.frame(width: 240)
            Panel(title: "Battery", plate: "13", mark: DS.C.markMeasure, fills: true, contentFills: true) {
                BatteryDiagram(tempsCelsius: device.r2?.tempsCelsius ?? [], tempsRaw: device.r2?.tempsRaw ?? [], tempsValid: device.r2?.tempSensorValid ?? [],
                               cells: device.r2?.cellsVolts ?? [], faults: device.r2?.cellFaults ?? [])
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Panel(title: "Live cell state", plate: "14", mark: DS.C.markMeasure,
                  accessory: showsDeviation ? "deviation from median" : "vendor colours",
                  accessoryColor: showsDeviation ? DS.C.warning : DS.C.textTertiary,
                  fills: true, contentFills: true) {
                VStack(alignment: .leading, spacing: DS.S.xs) {
                    CellBars(cells: device.r2?.cellsVolts ?? [],
                             faults: device.r2?.cellFaults ?? [],
                             barHeight: 96,
                             showsDeviation: showsDeviation)
                        .frame(maxHeight: .infinity, alignment: .top)
                    // The vendor's ramp is the default because it is what an
                    // operator already reads. It also cannot show a weak cell:
                    // its colour only leaves green above 3.68 V per cell, so
                    // everything from healthy to collapsed draws green. This
                    // switches to distance-from-median, which is the question
                    // being asked when someone stares at the bars.
                    Toggle("Colour by deviation", isOn: $showsDeviation)
                        .toggleStyle(.checkbox)
                        .font(DS.F.body)
                        .help("The vendor's colours run green below 3.68 V per cell, so a failing cell looks the same as a healthy one. This colours each cell by how far it sits from the pack median instead.")
                }
            }
        }
    }

    private func legendKey(_ color: Color, _ text: String) -> some View {
        HStack(spacing: DS.S.xs) {
            RoundedRectangle(cornerRadius: 1).fill(color).frame(width: 14, height: 3)
            Text(text).font(DS.F.micro).foregroundStyle(DS.C.textSecondary)
        }
    }

    // MARK: Load rail

    private var loadRail: some View {
        Panel(title: "Electronic load — SS01", plate: "04", mark: DS.C.markLoad, fills: true) {
            VStack(alignment: .leading, spacing: DS.S.md) {

                PanelSection(title: "Pack voltage") {
                    HStack(alignment: .firstTextBaseline, spacing: DS.S.xs) {
                        Text(device.packVoltage.map { String(format: "%.2f", $0) } ?? unknownValue)
                            .font(DS.F.primary)
                            .monospacedDigit()
                            .foregroundStyle(DS.C.text)
                        Text("V").font(DS.F.valueLarge).foregroundStyle(DS.C.textSecondary)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: DS.S.sm) {
                        ControlButton(device: device, command: .dischargeStart, role: .go,
                                      isActive: device.isDischarging)
                        ControlButton(device: device, command: .dischargeStop, role: .stop)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    if session.info.serial.trimmingCharacters(in: .whitespaces).isEmpty && !session.isRecording {
                        // Without a serial the run is filed as "unknown" and
                        // cannot be tied to its pack's history later.
                        Text("No serial number yet — type it below, or the run is saved as unknown.")
                            .font(DS.F.micro)
                            .foregroundStyle(DS.C.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    RowReading(label: "Current",
                               value: session.currentAmps.map { String(format: "%.1f A", $0) } ?? unknownValue)
                        .help("Constant 2 A. The SS01 is a current sink and the manual states the rate, which is why the protocol carries no current field at all.")
                }

                SectionRule()

                PanelSection(title: "Cutoff voltage") {
                    CutoffControl(value: $device.cutoffVoltage)
                }

                SectionRule()

                PanelSection(title: "Supervision") {
                    Toggle("Stop on status red", isOn: $device.stopOnStatusRed)
                        .toggleStyle(.checkbox).font(DS.F.body)
                        .help("Ends the test by itself if the pack's BMS reports a fault (status red) for longer than a moment. Same as the original's switch.")
                    Toggle("Record only above \(Int(session.recordGateVolts)) V",
                           isOn: $session.enforceRecordGate)
                        .toggleStyle(.checkbox).font(DS.F.body)
                        .help("The original's Rec ab 76V lamp. Judged on the pack at rest, before the load starts — a pack sags the moment two amps come out of it.")
                    Lamp(label: statusText, on: device.packStatusOK == false,
                         onColor: DS.C.alarm, square: true)
                        .help("Derived from the per-cell fault flags. Which field the original reads pack status from is not decoded.")
                }

                SectionRule()

                PanelSection(title: "Key level") {
                    KeyBarsColumn(bars: device.r2?.keyBars,
                                  percent: device.r2?.bmsCharge.map { Int((Double($0) / 255 * 100).rounded()) })
                }

                SectionRule()

                PanelSection(title: "Data query") {
                    TrafficLamps()
                }

                SectionRule()

                PanelSection(title: "Load temperature") {
                    RowReading(label: "Heatsink",
                               value: device.sss?.heatsinkCelsius.map { String(format: "%.0f °C", $0) } ?? unknownValue)
                        .help("SSS word 2, an NTC. Curve fitted on 2026-10-18 against the original's own heatsink readout, 19-67 °C, within about 1 °C. It settles near 66 °C at 2 A.")
                }

                Spacer(minLength: 0)

                ControlButton(device: device, command: .allStop, role: .stop)
            }
        }
    }

    private var statusText: String {
        switch device.packStatusOK {
        case .some(true): return "Pack status OK"
        case .some(false): return "Pack status RED" + (device.redReason.map { " · " + $0 } ?? "")
        case .none: return "Pack status unknown"
        }
    }

    // MARK: Identity and totals

    private var identityPanel: some View {
        Panel(title: "Battery data", plate: "12", mark: DS.C.markRecord, fills: true) {
            VStack(alignment: .leading, spacing: DS.S.xs) {
                serialField
                HStack(spacing: DS.S.sm) {
                    field("Rev.", $session.info.revision).frame(width: 60)
                    ValueDisplay(label: "Year", value: session.info.yearText, width: 64)
                }
                field("Customer", $session.info.customer)
                field("Tester", $session.info.tester)
            }
            .help("The year is derived from the serial number, the same way the original derives it. Revision is not derivable and stays manual.")
        }
    }

    /// The serial, with what it decodes to shown underneath as it is typed.
    ///
    /// This field is the key every archived test is matched on. A typo does
    /// not fail loudly — it starts a second, empty history for a pack that
    /// already had one, and that only surfaces on a re-test years later, which
    /// is exactly the moment the history was supposed to be there.
    ///
    /// So the derived build date appears live, an impossible one is called
    /// out, and a serial the Library has never seen is flagged as new rather
    /// than silently accepted. Suggestions come from packs already on disk, so
    /// a returning pack is a click rather than twelve characters retyped.
    private var serialField: some View {
        let typed = session.info.serial.trimmingCharacters(in: .whitespaces)
        let problem = session.info.serialProblem
        let matches = typed.count >= 2 ? BatteryLibrary.shared.serialsMatching(typed) : []
        let isKnown = matches.contains { $0.caseInsensitiveCompare(typed) == .orderedSame }
        return VStack(alignment: .leading, spacing: 2) {
            field("Serial number", $session.info.serial)
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(DS.F.micro)
                    .foregroundStyle(DS.C.warning)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !typed.isEmpty, let d = session.info.derivedDate {
                HStack(spacing: DS.S.xs) {
                    Text("built \(String(format: "%02d.%02d.%04d", d.day, d.month, d.year))")
                        .font(DS.F.micro)
                        .foregroundStyle(DS.C.textTertiary)
                    if isKnown {
                        Text("· known pack")
                            .font(DS.F.micro)
                            .foregroundStyle(DS.C.ok)
                    } else {
                        Text("· new to the library")
                            .font(DS.F.micro)
                            .foregroundStyle(DS.C.textTertiary)
                    }
                }
            }
            // Suggestions from packs already tested. Never more than four, so
            // it stays a shortcut rather than a list to read.
            if !isKnown, !matches.isEmpty {
                HStack(spacing: DS.S.xs) {
                    ForEach(matches.prefix(4), id: \.self) { s in
                        Button(s) { session.info.serial = s }
                            .buttonStyle(.plain)
                            .font(DS.F.micro)
                            .padding(.horizontal, DS.S.xs)
                            .padding(.vertical, 1)
                            .background(DS.C.keyFace)
                            .clipShape(RoundedRectangle(cornerRadius: DS.radiusSmall))
                    }
                }
            }
        }
    }

    private func field(_ label: String, _ binding: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
            TextField("", text: binding)
                .textFieldStyle(.plain)
                .font(DS.F.value)
                .padding(.horizontal, DS.S.sm)
                .padding(.vertical, 3)
                .background(DS.C.raised)
                .clipShape(RoundedRectangle(cornerRadius: DS.radiusSmall))
                .overlay(RoundedRectangle(cornerRadius: DS.radiusSmall)
                    .strokeBorder(DS.C.border, lineWidth: 1))
        }
    }

    private var totalsPanel: some View {
        Panel(title: "Running totals", plate: "15", mark: DS.C.markMeasure, fills: true) {
            VStack(alignment: .leading, spacing: DS.S.xs) {
                RowReading(label: "Discharge time", value: session.elapsedText)
                RowReading(label: "Ah to status red",
                           value: session.ahToStatusRed.map { String(format: "%.2f Ah", $0) } ?? unknownValue)
                RowReading(label: "Ah total",
                           value: session.ahAll.map { String(format: "%.2f Ah", $0) } ?? unknownValue)
                RowReading(label: "Energy",
                           value: session.wattHours.map { String(format: "%.0f Wh", $0) } ?? unknownValue)
                SectionRule()
                RowReading(label: "Cell spread",
                           value: device.r2.map { String(format: "%.3f V", $0.cellSpread) } ?? unknownValue)
                RowReading(label: "Difference (original)",
                           value: device.r2?.vendorDifference.map { String(format: "%.4f V", $0) } ?? unknownValue)
                RowReading(label: "Pack temp.",
                           value: device.r2?.systemTempCelsius.map { String(format: "%.1f °C", $0) } ?? unknownValue)
            }
        }
    }
}
