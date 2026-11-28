import SwiftUI
import Charts

/// The Steuerung page.
///
/// Three full-height columns: the charger down the left, the voltage chart and
/// the two secondary panels in the middle, cycles down the right. Every column
/// runs the whole height of the window, so nothing ends early and leaves a
/// rectangle of empty background — which is what the first layout did.
///
/// The grouping is the original's. What is not the original's is the number of
/// boxes: status, voltage, controls and serial traffic were four separate
/// panels and are now four sections of one, because a dozen outlined
/// rectangles at a dozen different heights reads as clutter rather than
/// structure.
struct ControlScreen: View {
    @ObservedObject var device: DeviceController
    @ObservedObject var session: TestSession

    var body: some View {
        HStack(alignment: .top, spacing: DS.S.sm) {
            chargerColumn.frame(width: 250)
            centreColumn
            cyclesColumn.frame(width: 240)
        }
        .padding(DS.S.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageBackground()
    }

    // MARK: Charger

    private var chargerColumn: some View {
        Panel(title: "Charger — SL02", plate: "01", mark: DS.C.markCharger, fills: true) {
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
                    .help("The sum of the 23 cells. R1 field 2 carries the charger's own display and only means anything while charging.")
                }

                SectionRule()

                PanelSection(title: "Status") {
                    RowReading(label: "Mode",
                               value: device.r1.map { $0.chargeMode == "2A" ? "2 A" : "0.6 A" } ?? unknownValue)
                    RowReading(label: "SL02 temp",
                               value: device.r1.map { String(format: "%.1f °C", $0.sl02TempCelsius) } ?? unknownValue)
                        .help("R1 field 2, °C = 1.7 × (1024 − raw) / 13 − 16 (the original's formula; 692 → 27.4 °C).")
                    Lamp(label: "Charger engaged", on: device.r1?.chargerEngaged == true, onColor: DS.C.ok)
                    Lamp(label: "Reanimation active", on: device.r1?.reanimationActive == true, onColor: DS.C.warning)
                    Lamp(label: "Reanimated before (R1[9] minutes > 0)", on: device.r1?.reanimationAttempted == true,
                         onColor: DS.C.textSecondary)
                }

                SectionRule()

                PanelSection(title: "Control") {
                    HStack(spacing: DS.S.sm) {
                        ControlButton(device: device, command: .modeLow,
                                      isActive: device.r1?.chargeMode == "0.6A")
                        ControlButton(device: device, command: .modeHigh,
                                      isActive: device.r1?.chargeMode == "2A")
                    }
                    HStack(spacing: DS.S.sm) {
                        ControlButton(device: device, command: .chargeOn, role: .go)
                        ControlButton(device: device, command: .chargeOff, role: .stop)
                    }
                    Footnote(
                        short: "Charging on is a sequence, not one command.",
                        full: "SSA32 to stop the load, then STA, then LE about 2.1 s later. That is exactly what the original's own Laden EIN button does — LE is not on any button, it hangs off a delay chain."
                    )
                }

                SectionRule()

                PanelSection(title: "Data query") {
                    TrafficLamps()
                    RowReading(label: "Poll", value: "R1 · SSW89 · SSS")
                    RowReading(label: "R2", value: "every 20")
                    ControlButton(device: device, command: .readSLVersion)
                    RowReading(label: "SL version", value: unknownValue)
                }

                SectionRule()

                PanelSection(title: "Pack") {
                    RowReading(label: "Cell spread",
                               value: device.r2.map { String(format: "%.3f V", $0.cellSpread) } ?? unknownValue)
                    RowReading(label: "Lowest cell",
                               value: device.r2?.cellsVolts.min().map { String(format: "%.2f V", $0) } ?? unknownValue)
                    RowReading(label: "Highest cell",
                               value: device.r2?.cellsVolts.max().map { String(format: "%.2f V", $0) } ?? unknownValue)
                    RowReading(label: "Pack temp. (TS)",
                               value: device.r2?.systemTempCelsius.map { String(format: "%.1f °C", $0) } ?? unknownValue)
                        .help("The original's formula, traced in its circuit: (field 7 x 255 + field 8) / 17. Matches its screen.")
                    RowReading(label: "V_Grenze (calib.)",
                               value: device.r1?.ratedCapacityMah.map { String($0) } ?? unknownValue)
                    Lamp(label: packStatusText, on: device.packStatusOK == false,
                         onColor: DS.C.alarm, square: true)
                }

                Spacer(minLength: 0)
            }
        }
    }

    private var packStatusText: String {
        switch device.packStatusOK {
        case .some(true): return "Pack status OK"
        case .some(false): return "Pack status RED" + (device.redReason.map { " · " + $0 } ?? "")
        case .none: return "Pack status unknown"
        }
    }

    // MARK: Centre

    /// Says in words what the line is doing, because the line cannot.
    ///
    /// A charge climbing a volt in ten minutes is a two-pixel slope on a
    /// 55–86 V axis. This prints the direction, the rate and the change over
    /// the window, so "is it moving?" is answered by reading rather than by
    /// squinting.
    private var trendReadout: some View {
        HStack(spacing: DS.S.sm) {
            if let t = device.idleTrend {
                let rising = t.direction == "rising"
                let falling = t.direction == "falling"
                Text(rising ? "▲" : (falling ? "▼" : "—"))
                    .font(DS.F.value)
                    .foregroundStyle(rising ? DS.C.ok : (falling ? DS.C.warning : DS.C.textTertiary))
                Text(t.direction.uppercased())
                    .font(DS.F.label)
                    .kerning(DS.tracking)
                    .foregroundStyle(DS.C.text)
                if t.direction != "steady" {
                    Text(String(format: "%+.3f V/min", t.voltsPerMinute))
                        .font(DS.F.value)
                        .monospacedDigit()
                        .foregroundStyle(DS.C.textSecondary)
                }
                Text(String(format: "over %.0f min", t.span / 60))
                    .font(DS.F.micro)
                    .foregroundStyle(DS.C.textTertiary)
            } else {
                Text("Not a test — the pack at rest. Recording starts when the load does.")
                    .font(DS.F.micro)
                    .foregroundStyle(DS.C.textTertiary)
            }
        }
        .padding(.horizontal, DS.S.sm)
        .padding(.vertical, DS.S.xs)
        .background(DS.C.display)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .padding(DS.S.xs)
    }

    /// The usual 55-86 V window, widened to fit the pack when it is outside
    /// it. A fixed window drew the 42 V reanimated pack of 2026-10-18 below
    /// the visible area, and the owner read the empty chart as no data.
    static func voltDomain(_ volts: [Double]) -> ClosedRange<Double> {
        let lo = min(55, ((volts.min() ?? 55) - 2).rounded(.down))
        let hi = max(86, ((volts.max() ?? 86) + 1).rounded(.up))
        return lo...hi
    }

    /// The pack at rest moves tenths of a volt, invisible on the 55-86 V
    /// test window (owner 2026-10-20: "line look so bad"). Zoom to the data,
    /// at least 2 V tall, whole volts at the edges.
    static func idleDomain(_ volts: [Double]) -> ClosedRange<Double> {
        guard let lo = volts.min(), let hi = volts.max() else { return 55...86 }
        let mid = (lo + hi) / 2, half = max(1.0, (hi - lo) / 2 + 0.5)
        return (mid - half).rounded(.down)...(mid + half).rounded(.up)
    }

    private var centreColumn: some View {
        VStack(spacing: DS.S.sm) {
            Panel(title: "Pack voltage", plate: "02", mark: DS.C.markMeasure,
                  accessory: session.isRecording ? "recording"
                             : (device.idleTrace.count > 1 ? "live · not recording" : nil),
                  accessoryColor: session.isRecording ? DS.C.ok : DS.C.textTertiary,
                  fills: true, contentFills: true) {
                Group {
                    if session.samples.count > 1 {
                        Chart {
                            ForEach(session.plotSamples) { s in
                                if let v = s.packVoltage {
                                    LineMark(x: .value("Elapsed", s.minutes), y: .value("Volts", v))
                                        .foregroundStyle(DS.C.accent)
                                }
                            }
                        }
                        .chartYScale(domain: Self.voltDomain(session.plotSamples.compactMap(\.packVoltage)))
                        .chartXAxisLabel("minutes")
                        .chartYAxisLabel("V")
                    } else if device.idleTrace.count > 1 {
                        // The pack as it sits, drawn dim and captioned so it
                        // cannot be read as a recorded run. A blank rectangle
                        // on a connected bench reads as a broken app; this
                        // says "the link is alive and here is the pack",
                        // without logging anything.
                        Chart {
                            ForEach(device.idleTrace) { s in
                                LineMark(x: .value("Time", s.at), y: .value("Volts", s.volts),
                                         series: .value("Line", "Pack"))
                                    .interpolationMethod(.monotone)
                                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                                    .foregroundStyle(DS.C.text)
                            }
                            if let last = device.idleTrace.last {
                                PointMark(x: .value("Time", last.at), y: .value("Volts", last.volts))
                                    .symbolSize(40)
                                    .foregroundStyle(DS.C.text)
                            }
                            ForEach(device.slTrace) { s in
                                LineMark(x: .value("Time", s.at), y: .value("Volts", s.volts),
                                         series: .value("Line", "Charger"))
                                    .interpolationMethod(.monotone)
                                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                                    .foregroundStyle(DS.C.accent)
                            }
                        }
                        .chartYScale(domain: Self.idleDomain(device.idleTrace.map(\.volts) + device.slTrace.map(\.volts)))
                        .chartXAxis(.hidden)
                        .chartYAxisLabel("V")
                        .overlay(alignment: .topLeading) { trendReadout }
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: DS.radiusSmall).fill(DS.C.raised)
                            Text(device.link.isConnected
                                 ? "Waiting for the first cell read."
                                 : "The chart fills once a test is running.")
                                .font(DS.F.body)
                                .foregroundStyle(DS.C.textTertiary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)

            HStack(alignment: .top, spacing: DS.S.sm) {
                reanimationPanel
                cellScanPanel
            }
            .frame(height: 300)
        }
    }

    private var reanimationPanel: some View {
        Panel(title: "Battery reanimation", plate: "05", mark: DS.C.markCharger, fills: true) {
            VStack(alignment: .leading, spacing: DS.S.sm) {
                HStack(spacing: DS.S.sm) {
                    ControlButton(device: device, command: .reanimateStart, role: .go)
                    ControlButton(device: device, command: .reanimateStop, role: .stop)
                }
                HStack(spacing: DS.S.md) {
                    ValueDisplay(label: "Minutes",
                                 value: device.r1.map { $0.reanimationActive || $0.reanimationMinutes > 0 ? String($0.reanimationMinutes) : unknownValue } ?? unknownValue,
                                 width: 56)
                    ValueDisplay(label: "Error time",
                                 value: device.r1?.reanimationPulses.map(String.init) ?? unknownValue,
                                 width: 84)
                }
                RowReading(label: "Error limit", value: "21001")
                    .help("R1[10] counts error time during a run; the charger ends the run when it reaches 21001 (the original's Grenze ErrorZEIT). On an awake pack it gets there in about 15 s.")
                Banner(text: "Never leave the battery unattended. Needs the vendor's red cable.",
                       tone: DS.C.alarm)
                Footnote(
                    short: "START sends MRE; the charger ends it by itself.",
                    full: "Reanimation runs 10 s to 10 min. Then unplug and replug the pack and read the cells: if R2 shows real cell voltages, the BMS woke up. STOP sends MRA to end it early."
                )
            }
        }
    }

    private var cellScanPanel: some View {
        Panel(title: "Manual cell scan", plate: "06", mark: DS.C.markMeasure, fills: true) {
            VStack(alignment: .leading, spacing: DS.S.sm) {
                CellBars(cells: device.r2?.cellsVolts ?? [],
                         faults: device.r2?.cellFaults ?? [],
                         barHeight: 130)
                HStack(spacing: DS.S.sm) {
                    ControlButton(device: device, command: .cellScan)
                    ValueDisplay(label: "Channel", value: String(device.channel), width: 40)
                    ValueDisplay(label: "Cell",
                                 value: device.channelCellVoltage.map { String(format: "%.2f", $0) } ?? "—",
                                 unit: "V", width: 70)
                    VStack(spacing: 2) {
                        ControlButton(device: device, command: .channelUp, showsOriginalCaption: false)
                        ControlButton(device: device, command: .channelDown, showsOriginalCaption: false)
                    }
                    .frame(width: 36)
                }
            }
        }
    }

    // MARK: Cycles

    private var cyclesColumn: some View {
        Panel(title: "Cycles", plate: "07", mark: DS.C.markSystem, fills: true) {
            VStack(alignment: .leading, spacing: DS.S.md) {
                PanelSection(title: "Phase") {
                    // `r1.testActive` belongs to the **SL02 charger**, not the
                    // load. Measured both ways: it read 0 on 2026-09-05 with
                    // the SS01 drawing 2 A, and 1 on 2026-09-06 with the pack
                    // charging. So it lights "Charging", and the load's own
                    // state — `SSS` word 4 — lights "Discharging".
                    //
                    // It was wired the other way round, with "Charging"
                    // hardcoded to false, so a charging pack reported itself
                    // as discharging. Same root cause as the `isDischarging`
                    // defect, in a second place that direct use of
                    // `r1.testActive` hid.
                    Lamp(label: "Charging", on: device.r1?.chargerEngaged == true)
                    Lamp(label: "Discharging", on: device.isDischarging)
                }

                SectionRule()

                PanelSection(title: "Counters") {
                    RowReading(label: "Preset", value: "0")
                    RowReading(label: "Done", value: "0")
                    RowReading(label: "Balance time", value: unknownValue)
                    ControlButton(device: device, command: .balanceReset)
                }

                SectionRule()

                PanelSection(title: "Run") {
                    HStack(spacing: DS.S.sm) {
                        ControlButton(device: device, command: .cycleStart, role: .go,
                                      showsOriginalCaption: false)
                        ControlButton(device: device, command: .cycleStop, role: .stop,
                                      showsOriginalCaption: false)
                    }
                    ControlButton(device: device, command: .cycleReset, showsOriginalCaption: false)
                    Footnote(
                        short: "Blocked on the balance-complete signal.",
                        full: "The cycle sequence is charge, balance, discharge, recharge. Every command it needs is known; the signal that says a balance phase has finished is not decoded, and sequencing blind would leave a pack charging unsupervised."
                    )
                }

                Spacer(minLength: 0)

                ControlButton(device: device, command: .allStop, role: .stop)
            }
        }
    }
}
