import SwiftUI

/// The System page: every raw field, the command console, what is still
/// unknown, and who this is all built on.
///
/// This is the only page where raw protocol values are allowed to appear.
/// `archive/SPEC.md` §1 lists putting them on an operator screen as one of the four
/// reasons an earlier build was rejected, and that still holds — but they
/// have to live somewhere, because probing `R3` against real hardware is the
/// single highest-value thing left to do on this project.
struct SystemScreen: View {
    @ObservedObject var device: DeviceController

    @State private var commandText = ""

    var body: some View {
        HStack(alignment: .top, spacing: DS.S.sm) {
            VStack(spacing: DS.S.sm) {
                consolePanel
                gapsPanel
                creditsPanel
            }
            .frame(width: 420)

            VStack(spacing: DS.S.sm) {
                framePanel("R1 — 14 fields", fields: device.r1?.rawFields ?? [], notes: r1Notes)
                framePanel("R2 — \(device.r2?.rawFields.count ?? 75) fields", fields: device.r2?.rawFields ?? [], notes: r2Notes,
                           fills: true)
                framePanel("SSS — 12 fields", fields: device.sss?.rawFields ?? [], notes: sssNotes)
            }
        }
        .padding(DS.S.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageBackground()
    }

    // MARK: Console

    private var consolePanel: some View {
        Panel(title: "Command console", plate: "40", mark: DS.C.markSystem, fills: true, contentFills: true) {
            VStack(alignment: .leading, spacing: DS.S.sm) {
                Text("Fifteen commands exist and no more — the same set appears in every published build between 2015 and 2018. R3 and R4 answered for the first time on 5 September 2026; R3 returns the SL02 firmware banner, R4 eight fields.")
                    .font(DS.F.micro)
                    .foregroundStyle(DS.C.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: DS.S.sm) {
                    TextField("Command, e.g. R3", text: $commandText)
                        .textFieldStyle(.plain)
                        .font(DS.F.value)
                        .padding(.horizontal, DS.S.sm)
                        .padding(.vertical, DS.S.xs)
                        .background(DS.C.raised)
                        .clipShape(RoundedRectangle(cornerRadius: DS.radiusSmall))
                        .overlay(RoundedRectangle(cornerRadius: DS.radiusSmall)
                            .strokeBorder(DS.C.border, lineWidth: 1))
                        .onSubmit(send)
                    Button("Send", action: send)
                        .disabled(commandText.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                HStack(spacing: DS.S.sm) {
                    ControlButton(device: device, command: .readR3, showsOriginalCaption: false)
                    ControlButton(device: device, command: .readR4, showsOriginalCaption: false)
                }

                Divider().overlay(DS.C.hairline)

                if device.consoleLog.isEmpty {
                    Text("Nothing sent yet.")
                        .font(DS.F.micro)
                        .foregroundStyle(DS.C.textTertiary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: DS.S.xs) {
                            ForEach(device.consoleLog) { entry in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("→ \(entry.command)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(DS.C.accent)
                                    Text("← \(entry.reply)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(DS.C.textSecondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        }
    }

    private func send() {
        let text = commandText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        device.sendRaw(text)
        commandText = ""
    }

    // MARK: Raw frames

    private func framePanel(_ title: String, fields: [String], notes: [Int: (String, Confidence)],
                            fills: Bool = false) -> some View {
        Panel(title: title, accessory: fields.isEmpty ? "waiting" : nil, fills: fills) {
            if fields.isEmpty {
                Text("No frame received yet.")
                    .font(DS.F.micro)
                    .foregroundStyle(DS.C.textTertiary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: DS.S.xs), count: 8),
                          spacing: DS.S.xs) {
                    ForEach(Array(fields.enumerated()), id: \.offset) { i, value in
                        let note = notes[i]
                        VStack(spacing: 0) {
                            HStack(spacing: 2) {
                                Text("\(i)")
                                    .font(.system(size: 8))
                                    .foregroundStyle(DS.C.textTertiary)
                                Text(note?.1.mark ?? Confidence.unknown.mark)
                                    .font(.system(size: 8))
                                    .foregroundStyle(note?.1.color ?? Confidence.unknown.color)
                            }
                            Text(value)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(DS.C.text)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 2)
                        .background(DS.C.raised)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .help(note.map { "\($0.0) — \($0.1.label)" } ?? "Not decoded")
                    }
                }
            }
        }
    }

    enum Confidence {
        case confirmed, strong, derived, unknown

        var mark: String {
            switch self {
            case .confirmed: return "✓"
            case .strong: return "~"
            case .derived: return "≈"
            case .unknown: return "?"
            }
        }
        var color: Color {
            switch self {
            case .confirmed: return DS.C.ok
            case .strong, .derived: return DS.C.warning
            case .unknown: return DS.C.textTertiary
            }
        }
        var label: String {
            switch self {
            case .confirmed: return "confirmed"
            case .strong: return "strong, single-run evidence"
            case .derived: return "derived, one assumption remains"
            case .unknown: return "not decoded"
            }
        }
    }

    private var r1Notes: [Int: (String, Confidence)] {
        [
            0: ("Charge mode: 0 = 0.6 A, 1 = 2 A", .confirmed),
            1: ("Charger engaged. 1 only while charging (2026-10-18 audit, about 80,000 frames)", .confirmed),
            2: ("SL02 temperature, raw. Falls as it heats; 692 against the original's 27 °C", .strong),
            3: ("Pack voltage as the SL02 sees it: 10 x SSS word 1. Only while engaged; 0 right after each R2. Not mAh", .confirmed),
            8: ("Reanimation active", .confirmed),
            9: ("Minutes of the last reanimation, kept after it ends", .confirmed),
            4: ("Calibration value, 670 (echo of R4)", .confirmed),
            5: ("Calibration value, 680 (echo of R4)", .confirmed),
            6: ("Calibration value, 580 (echo of R4)", .confirmed),
            7: ("Charger PWM value, about 50 while charging", .confirmed),
            10: ("Reanimation error-time limit (21001 seen)", .confirmed),
            11: ("End-of-charge ramp, 0 to 3000. The charge stops at 3000; an R2 read resets it", .strong),
            12: ("Balancing, 1 while the pack balances", .confirmed),
            13: ("V_Grenze calibration, 8000 (echo of R4). Not a capacity", .confirmed),
        ]
    }

    private var r2Notes: [Int: (String, Confidence)] {
        var n: [Int: (String, Confidence)] = [
            0: ("Frame check, about 242 (must be 220-250)", .confirmed),
            3: ("Frame check, about 241 (must be 220-250)", .confirmed),
            9: ("Frame check, about 227 (must be 220-250)", .confirmed),
            7: ("TS high part, with field 8", .confirmed),
            8: ("TS, pack system temperature with field 7: (f7 x 255 + f8) / 17 °C", .confirmed),
            14: ("BMS charge level 0-255. Key bars = how many of 12, 35, 70, 94, 128, 152, 187, 210 it passes", .confirmed),
        ]
        for i in [1, 2, 4, 5, 10, 11] { n[i] = ("BMS fault field. Any value other than 0 = status red", .confirmed) }
        for i in 15...37 { n[i] = ("Cell \(i - 14) voltage, 2.0 + raw / 128 V (corrected 2026-10-20)", .confirmed) }
        for i in 38...60 { n[i] = ("Cell \(i - 37) flag, 1 = ok. Read 1 in every frame on record, even at 1.7 V a cell: it does not flag a weak cell", .confirmed) }
        for (k, i) in (61...64).enumerated() { n[i] = ("Pack sensor T\([2, 1, 4, 3][k]), raw / 6.27 °C", .confirmed) }
        for i in 65...68 { n[i] = ("Sensor \(i - 64) valid flag; 0 = sensor missing", .confirmed) }
        return n
    }

    private var sssNotes: [Int: (String, Confidence)] {
        [
            1: ("Alternates 87/89. Not a readback of the SSW89 keepalive", .unknown),
            // Fields 8 and 9 are word 4's high and low byte. It is the field
            // the app now reads the load state from, so it is marked on both.
            3: ("Low byte of word 1, the pack voltage: word 1 / 10 = volts, as the original displays it (confirmed 2026-10-20 against a handheld BMS tester). Shown as the pack voltage", .confirmed),
            5: ("Low byte of word 2, the SS01 heatsink. 603 measured against the original's own 31 C reading", .strong),
            7: ("Low byte of word 3, tracks word 2 to within 6 counts — the second heatsink channel", .strong),
            8: ("High byte of word 4, the load-state indicator: 78 = SS EIN, 556 = SS AUS", .confirmed),
            9: ("Low byte of word 4, the load-state indicator: 82 measured running, 550 measured off", .confirmed),
        ]
    }

    // MARK: Gaps

    private var gapsPanel: some View {
        Panel(title: "What is still open", plate: "42", mark: DS.C.markSystem, fills: true) {
            VStack(alignment: .leading, spacing: DS.S.sm) {
                gap("Real discharge current", "Neither this app nor the original measures it. Ah = 2 A x time. A clamp meter on a load lead during a test would confirm the 2.00 A (owner check O2).")
                gap("R2 fields 69-71 (\"UHC\")", "\"UHC-Byte 1/2/3\" in the original, next to a \"uHiCap Akku\" switch. Always 0 on our LiFePO4 packs (7,680 frames): most likely bytes only high-capacity packs send. Not used.")
                gap("R3 field 1", "A measurement (953, then 970). Press Send R3 with the charger off and again while charging: if it moves with the charge it is a voltage, if with the SL02 temperature a temperature.")
                Text("Decoded since the first build: R1 4-7, 10, 12, 13; R2 fault fields, key bars, TS, sensor order and cell flags; heatsink °C (the original's formula); cell scan = an R2 read; cell volts 2.0 + raw / 128 (checked with a handheld tester, 20 Oct). See PROTOCOL.md.")
                    .font(DS.F.micro)
                    .foregroundStyle(DS.C.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func gap(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(DS.F.label).foregroundStyle(DS.C.text)
            Text(text)
                .font(DS.F.micro)
                .foregroundStyle(DS.C.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Credits

    private var creditsPanel: some View {
        Panel(title: "Credits", plate: "43", mark: DS.C.markSystem, fills: true) {
            VStack(alignment: .leading, spacing: DS.S.md) {
                credit(
                    "Robert Pukshofer — Graz, Austria · pukshofer.com",
                    """
                    Designer and builder of the SL01/SL02 charger, the SS01 electronic load, and the original SL-SS-GUI software. \
                    Every command name, every label, both colour ramps, both reference discharge curves and the battery photo used \
                    in this app come from his own public downloads and manuals. He has said the protocol work behind them took him \
                    two years. This app is a rebuild against that protocol, not a copy of his code.
                    """
                )
                credit(
                    "martinbogo — pt-battery-diagnostics, MIT licensed",
                    """
                    Public documentation of the Segway PT pack's own I²C interface. Two facts in this decode rest on it: the 10-bit \
                    cell ADC at 7.820 mV per step, the same step as the corrected 2.0 + raw / 128 volt scale, and a 0.0625 °C per count \
                    temperature format (the app now uses the original program's own / 6.27 sensor scale).
                    """
                )
                credit(
                    "Segway Inc.",
                    "Segway is their trademark, used here only to name the hardware being tested."
                )
                credit(
                    "Abacom — ProfiLab-Expert",
                    "The engine the original SL-SS-GUI runs on."
                )
                Divider().overlay(DS.C.hairline)
                credit(
                    "Plateau — built with Claude",
                    "This application. Built for macOS against the SL02 and SS01 serial protocol."
                )
            }
        }
    }

    private func credit(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(DS.F.label).foregroundStyle(DS.C.text)
            Text(body)
                .font(DS.F.micro)
                .foregroundStyle(DS.C.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
