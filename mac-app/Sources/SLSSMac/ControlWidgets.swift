import SwiftUI

/// A bench control.
///
/// Controls this app cannot drive still appear. They render greyed, do not
/// respond, and carry a tooltip saying what is missing. That is deliberate:
/// an operator who knows the original should be able to see the whole
/// instrument and how much of it is connected, rather than wonder whether a
/// control was forgotten or does not exist here.
struct ControlButton: View {
    @ObservedObject var device: DeviceController
    let command: Command
    var role: Role = .normal
    var isActive: Bool = false
    /// The original program's German caption under the key. Off everywhere
    /// since 21 Oct (owner: no German on the English screen).
    var showsOriginalCaption: Bool = false
    var argument: String? = nil

    enum Role { case normal, go, stop }

    @State private var confirming = false

    private var enabled: Bool { command.isEnabled }
    private var busy: Bool { device.pendingCommand == command.title }

    var body: some View {
        Button {
            if command.needsConfirmation { confirming = true } else { device.run(command, argument: argument) }
        } label: {
            VStack(spacing: 0) {
                Text(command.title)
                    .font(DS.F.key)
                    .kerning(0.3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if showsOriginalCaption, let caption = command.originalCaption {
                    Text(caption)
                        .font(DS.F.micro)
                        .opacity(0.55)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DS.S.sm)
            .padding(.horizontal, DS.S.sm)
            .background(face)
            .foregroundStyle(legend)
            .clipShape(RoundedRectangle(cornerRadius: DS.radiusKey))
            .opacity(busy ? 0.55 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(helpText)
        // Named for VoiceOver and for UI scripting: without it every key
        // reads as "button" and can only be found by screen position.
        .accessibilityLabel(command.title)
        .accessibilityHint(command.originalCaption ?? "")
        .confirmationDialog(command.title, isPresented: $confirming) {
            Button(command.title, role: .destructive) { device.run(command, argument: argument) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(command == .reanimateStart
                 ? "Reanimation pulses a deep-discharged pack through the vendor's red cable. Stay at the bench until it ends (10 s to 10 min)."
                 : "This acts on the battery. The SS01's own 40 V floor, 15-second watchdog, over-temperature cutoff and fuse still apply independently of this app.")
        }
    }

    private var helpText: String {
        if let reason = command.disabledReason { return reason }
        let wire = command.wireSequence.joined(separator: " → ")
        return wire.isEmpty ? command.title : "Sends \(wire)"
    }

    /// A key is a solid cap. Dead keys are a flatter, darker cap with a dim
    /// legend — visibly a key that is there and cannot be pressed, rather than
    /// a button that has been faded out.
    private var face: Color {
        guard enabled else { return DS.C.keyDead }
        if isActive { return DS.C.keyOn }
        switch role {
        case .go: return DS.C.keyGo
        case .stop: return DS.C.keyStop
        case .normal: return DS.C.keyFace
        }
    }

    private var legend: Color {
        guard enabled else { return DS.C.keyDeadLegend }
        if isActive { return DS.C.keyLegendInverse }
        switch role {
        case .go, .stop: return DS.C.keyLegendInverse
        case .normal: return DS.C.keyLegend
        }
    }
}

/// Indicator lamp. The original uses a great many of these.
struct Lamp: View {
    let label: String
    let on: Bool
    var onColor: Color = DS.C.ok
    var square: Bool = false

    var body: some View {
        HStack(spacing: DS.S.sm) {
            Group {
                if square {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(on ? onColor : DS.C.textTertiary.opacity(0.25))
                } else {
                    Circle().fill(on ? onColor : DS.C.textTertiary.opacity(0.25))
                }
            }
            .frame(width: 9, height: 9)
            .overlay {
                Group {
                    if square {
                        RoundedRectangle(cornerRadius: 2).strokeBorder(DS.C.border, lineWidth: 0.5)
                    } else {
                        Circle().strokeBorder(DS.C.border, lineWidth: 0.5)
                    }
                }
            }
            if !label.isEmpty {
                Text(label)
                    .font(DS.F.body)
                    .foregroundStyle(on ? DS.C.text : DS.C.textSecondary)
            }
        }
    }
}

/// The cutoff-voltage control: a field and a slider, as in the original.
///
/// This is not a device setting. In the original it is a `TBTSlider`, the
/// software holds the value, and the software stops the load when the
/// measured voltage reaches it. Same here. Exhaustive search across a
/// three-hour capture found no field anywhere holding 66, 660, 6600 or 33
/// while the slider sat at 66 V, which confirms it is never transmitted.
struct CutoffControl: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 40...80

    var body: some View {
        VStack(alignment: .leading, spacing: DS.S.sm) {
            HStack(alignment: .firstTextBaseline, spacing: DS.S.sm) {
                Text(String(format: "%.0f", value))
                    .font(DS.F.valueLarge)
                    .monospacedDigit()
                    .foregroundStyle(DS.C.text)
                    .frame(width: 46, alignment: .trailing)
                    .padding(.horizontal, DS.S.sm)
                    .padding(.vertical, DS.S.xs)
                    .background(DS.C.raised)
                    .clipShape(RoundedRectangle(cornerRadius: DS.radiusSmall))
                    .overlay(RoundedRectangle(cornerRadius: DS.radiusSmall)
                        .strokeBorder(DS.C.border, lineWidth: 1))
                Text("V").font(DS.F.body).foregroundStyle(DS.C.textSecondary)
                Spacer()
                Stepper("", value: $value, in: range, step: 1).labelsHidden()
            }
            Slider(value: $value, in: range, step: 1)
            Text("Standard is 60 V. The manual asks for it to be left there so results stay comparable, and warns that setting it too low can damage the pack.")
                .font(DS.F.micro)
                .foregroundStyle(DS.C.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The `Live Zellenzustand` panel: 23 segmented cell bars with the original's
/// scale marks, and the `Fehler (bei rot)` lamp row beneath.
///
/// The vendor labels this row "error, when red", which is why they are fault
/// lamps here and not the balance flags they were once documented as.
struct CellBars: View {
    /// Twenty-three cell voltages.
    let cells: [Double]
    /// Twenty-three fault flags, true meaning a fault.
    let faults: [Bool]
    var barHeight: CGFloat = 110
    var showsScale: Bool = true
    /// Colour by distance from the pack median instead of by the vendor's
    /// absolute ramp. Off by default: his encoding is what an operator
    /// already reads, and it stays the one they see unless they ask.
    var showsDeviation: Bool = false

    /// The cell furthest from the median, which is the one worth naming.
    private var worstDeviation: (index: Int, volts: Double)? {
        guard let med = VendorRamp.median(cells) else { return nil }
        return cells.enumerated()
            .max { abs($0.element - med) < abs($1.element - med) }
            .map { ($0.offset, $0.element) }
    }

    /// The original's bar range, stated in the manual.
    private let vMin = 2.0
    private let vMax = 4.0
    private let segments = 16

    var body: some View {
        HStack(alignment: .top, spacing: DS.S.sm) {
            VStack(alignment: .leading, spacing: DS.S.xs) {
                // Cell number ruler, marked every other cell as the original.
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(0..<23, id: \.self) { i in
                        Text(i % 2 == 0 ? "C\(i + 1)" : "")
                            .font(.system(size: 7))
                            .foregroundStyle(DS.C.textTertiary)
                            .frame(maxWidth: .infinity)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(width: 14)
                    }
                }
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(0..<23, id: \.self) { i in
                        bar(index: i)
                    }
                }
                HStack(spacing: 2) {
                    ForEach(0..<23, id: \.self) { i in
                        let fault = i < faults.count && faults[i]
                        Circle()
                            .fill(fault ? DS.C.alarm : DS.C.textTertiary.opacity(0.22))
                            .frame(width: 7, height: 7)
                            .frame(width: 14)
                    }
                }
                if showsDeviation, let med = VendorRamp.median(cells), let worst = worstDeviation {
                    Text(String(format: "Deviation from the pack median %.2f V — worst cell C%d at %+d mV. Under 20 mV normal, 20-50 amber, over 50 red.",
                                med, worst.index + 1, Int((worst.volts - med) * 1000)))
                        .font(DS.F.micro)
                        .foregroundStyle(DS.C.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Fault — a lamp turns red when that cell reports a fault")
                        .font(DS.F.micro)
                        .foregroundStyle(DS.C.textTertiary)
                }
            }
            if showsScale { scale }
        }
    }

    /// Vendor colours, or deviation colours when asked for.
    private func litColor(index i: Int, percent: Double) -> Color {
        guard showsDeviation,
              let med = VendorRamp.median(cells),
              i < cells.count else {
            return VendorRamp.cellColor(percent: percent)
        }
        return VendorRamp.deviationColor(cellVolts: cells[i], median: med)
    }

    private func bar(index i: Int) -> some View {
        let v = i < cells.count ? cells[i] : 0
        let filled = Int((clamp((v - vMin) / (vMax - vMin)) * Double(segments)).rounded())
        let percent = VendorRamp.percent(forCellVolts: v)
        // A cell that answers but sits under the 2 V floor of the scale would
        // draw as an empty bar, the same as a cell that does not answer. The
        // reanimated pack of 2026-10-18 read 1.7-1.9 V a cell and the owner
        // saw "no data". Light the bottom segment in the alarm colour instead.
        let belowScale = v > 0 && v < vMin
        return VStack(spacing: 1) {
            ForEach(0..<segments, id: \.self) { s in
                let lit = (segments - s) <= filled
                let isBottom = s == segments - 1
                Rectangle()
                    .fill(belowScale && isBottom ? DS.C.alarm
                          : lit ? litColor(index: i, percent: percent)
                              : DS.C.textTertiary.opacity(0.18))
                    .frame(height: (barHeight - CGFloat(segments)) / CGFloat(segments))
            }
        }
        .frame(width: 14)
        .help(belowScale ? String(format: "C%d  %.2f V, below the 2 V scale", i + 1, v)
              : v > 0 ? String(format: "C%d  %.2f V  (%.0f %%)", i + 1, v, percent) : "C\(i + 1)  \(unknownValue)")
    }

    private var scale: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("= 4 V").font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
            Spacer(minLength: 0)
            Text("= 3 V").font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
            Spacer(minLength: 0)
            Text("= 2 V").font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
        }
        .frame(height: barHeight)
        .padding(.top, 12)
    }

    private func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
}

/// The vendor's two colour legends, as a column, exactly as the original
/// stacks them down the left of its diagrams.
struct ColorLegends: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DS.S.sm) {
            legend(title: "Temp.",
                   top: 50, bottom: 10,
                   marks: [(50, "50 °C"), (35, "35 °C"), (25, "25 °C"), (10, "10 °C")],
                   color: VendorRamp.tempColor)
            legend(title: "Cells",
                   top: 130, bottom: 0,
                   marks: [(130, "130 %"), (100, "100 %"), (0, "0 %")],
                   color: VendorRamp.cellColor)
        }
        .frame(maxHeight: .infinity)
    }

    private func legend(title: String, top: Double, bottom: Double,
                        marks: [(Double, String)],
                        color: @escaping (Double) -> Color) -> some View {
        VStack(alignment: .leading, spacing: DS.S.xs) {
            Text(title).font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
            HStack(alignment: .top, spacing: DS.S.xs) {
                Canvas { ctx, size in
                    let steps = Int(size.height)
                    for i in 0..<steps {
                        let t = Double(i) / Double(max(steps - 1, 1))
                        let v = top + (bottom - top) * t
                        ctx.fill(Path(CGRect(x: 0, y: CGFloat(i), width: size.width, height: 1)),
                                 with: .color(color(v)))
                    }
                }
                .frame(width: 12)
                .frame(maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 2))
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(DS.C.border, lineWidth: 0.5))
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(marks.enumerated()), id: \.offset) { _, m in
                        Text(m.1).font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
                        if m.0 != marks.last?.0 { Spacer(minLength: 0) }
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }
}

/// A large primary reading, the way the original gives pack voltage and
/// capacity their own panel.
struct HeadlineValue: View {
    let label: String
    let value: String
    let unit: String
    var well: Color = DS.C.display
    var font: Font = DS.F.primary

    var body: some View {
        VStack(alignment: .leading, spacing: DS.S.xs) {
            Text(label).font(DS.F.label).foregroundStyle(DS.C.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: DS.S.sm) {
                Text(value)
                    .font(font)
                    .monospacedDigit()
                    .foregroundStyle(DS.C.text)
                Text(unit).font(DS.F.valueLarge).foregroundStyle(DS.C.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DS.S.md)
            .padding(.vertical, DS.S.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(well)
            .clipShape(RoundedRectangle(cornerRadius: 2))
        }
    }
}

/// A banner. Used only for states an operator must not miss.
struct Banner: View {
    let text: String
    var tone: Color = DS.C.warning
    var systemImage: String = "exclamationmark.triangle.fill"

    var body: some View {
        HStack(spacing: DS.S.sm) {
            Image(systemName: systemImage)
            Text(text).font(DS.F.body)
            Spacer(minLength: 0)
        }
        .foregroundStyle(tone)
        .padding(.horizontal, DS.S.md)
        .padding(.vertical, DS.S.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tone.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusSmall))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusSmall)
            .strokeBorder(tone.opacity(0.35), lineWidth: 1))
    }
}
