import SwiftUI

/// Design tokens.
///
/// Two things are being served at once here, and they do not conflict.
///
/// **The original's structure is kept.** Same pages, same panel grouping,
/// same reading order, same information density. An operator who knows
/// SL-SS-GUI should find every control where they expect it. See
/// `ORIGINAL-UI.md`.
///
/// **The original's Windows-98 surface is not kept.** No sunken bevels, no
/// Arial, no dark-red bitmap buttons. Those were what ProfiLab could draw in
/// 2010, not decisions worth preserving. This uses native macOS materials and
/// typography instead.
///
/// ISA-101 still governs colour, exactly as in `RULES.md` §7: a neutral base,
/// with colour reserved for alarms, abnormal states and operator-initiated
/// changes. The one place that rule bends is the data diagrams, where the
/// vendor's own colour ramps are reproduced pixel-exactly — see `VendorRamp`.
/// That is not decoration; it is the encoding operators already read.
enum DS {

    // MARK: Colour
    //
    // Plateau 2.0 palette (19 Oct 2026): Teenage Engineering grey body, black
    // displays, one orange. Green and red still mean only go and stop.

    enum C {
        static let bg = Color("bg", light: 0xE6E4DF, dark: 0x1A1B1D)
        /// Panel surface, one step off the window ground. Flat, always.
        static let panel = Color("panel", light: 0xF7F6F3, dark: 0x232427)
        /// A control or readout sitting on a panel.
        static let raised = Color("raised", light: 0xEFEDE8, dark: 0x2B2C30)
        /// Hairline border. One pixel, no shadow.
        static let border = Color("border", light: 0xCFCDC7, dark: 0x34363A)
        /// Divider inside a panel, lighter than the panel border.
        static let hairline = Color("hairline", light: 0xDEDCD6, dark: 0x2C2E31)

        static let text = Color("text", light: 0x141516, dark: 0xF2F1ED)
        static let textSecondary = Color("text2", light: 0x5F5E59, dark: 0xA3A29D)
        static let textTertiary = Color("text3", light: 0x8A8984, dark: 0x6F6F6B)

        /// The single accent: active tab, focus, operator-initiated change.
        static let accent = Color("accent", light: 0xE5531A, dark: 0xFF5F1F)

        /// State colours. Only ever used to mean the state they name.
        static let ok = Color("ok", light: 0x1B8A4B, dark: 0x3DD68C)
        static let warning = Color("warn", light: 0xB26A00, dark: 0xF5A623)
        static let alarm = Color("alarm", light: 0xC4262C, dark: 0xE5484D)

        /// The headline measurement field. The original puts its capacity
        /// result in a pale yellow well; that one piece of its visual language
        /// is worth keeping because it marks the number the whole test is for.
        static let headlineWell = Color("well", light: 0xFCF8DC, dark: 0x0B0C0D)

        // Function markers.
        //
        // These identify a block of panel. They appear as a three-point bar in
        // the panel header and nowhere else — never as a fill. Colouring a
        // whole block by function would leave a real alarm with nowhere to
        // appear. See archive/DESIGN.md §2 and RULES.md §7.
        static let markCharger = Color("mk1", light: 0xB26A00, dark: 0xE08A22)
        static let markLoad = Color("mk2", light: 0xB03A34, dark: 0xE0645C)
        static let markMeasure = Color("mk3", light: 0xE5531A, dark: 0xFF7A3D)
        static let markRecord = Color("mk4", light: 0x1B8A4B, dark: 0x46C880)
        static let markSystem = Color("mk5", light: 0x5A5F6B, dark: 0x767D8C)

        // Keys.
        //
        // A key is a solid block with a legend on it, the way a key on an
        // instrument is a moulded cap with the legend printed on the cap. It
        // is not an outlined rectangle with tinted text — that reads as a web
        // button. Green and red still mean only go and stop.
        static let keyFace = Color("key", light: 0xFBFAF8, dark: 0x34363A)
        static let keyFacePressed = Color("keyp", light: 0xE4E2DD, dark: 0x3E4044)
        static let keyLegend = Color("keyl", light: 0x14161A, dark: 0xF2F4F7)
        static let keyDead = Color("keyd", light: 0xE9E7E2, dark: 0x26272A)
        static let keyDeadLegend = Color("keydl", light: 0xA5A29B, dark: 0x7C818B)
        static let keyGo = Color("keygo", light: 0x1B8A4B, dark: 0x27B463)
        static let keyStop = Color("keystop", light: 0xC4262C, dark: 0xD93B41)
        static let keyOn = Color("keyon", light: 0xE5531A, dark: 0xFF5F1F)
        /// Legend on a saturated key.
        static let keyLegendInverse = Color("keyli", light: 0x141516, dark: 0x141516)

        /// The well a measured value sits in — darker than the panel, so a
        /// number reads as a display rather than as text on a surface.
        static let display = Color("disp", light: 0xE2E0DA, dark: 0x0B0C0D)
    }

    // MARK: Type
    //
    // Mixed case throughout — all caps measurably slows reading. Numerics are
    // monospaced with tabular figures so digits do not jitter as values update.

    enum F {
        static let micro = Font.system(size: 9)
        static let label = Font.system(size: 10, weight: .medium)
        static let body = Font.system(size: 12)
        static let sectionTitle = Font.system(size: 10, weight: .semibold)
        /// Panel plate code — the silk-screened number on a front panel.
        static let plate = Font.system(size: 10, weight: .bold, design: .monospaced)
        /// Key legends. Mono, because every legend on an instrument is.
        static let key = Font.system(size: 12, weight: .medium, design: .monospaced)
        static let value = Font.system(size: 14, weight: .medium, design: .monospaced)
        static let valueLarge = Font.system(size: 20, weight: .medium, design: .monospaced)
        static let primary = Font.system(size: 34, weight: .medium, design: .monospaced)
        static let headline = Font.system(size: 42, weight: .medium, design: .monospaced)
    }

    // MARK: Spacing — 4/8 pt grid

    enum S {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }

    /// Panels are plates: nearly square. Keys are keys: generously rounded.
    static let radius: CGFloat = 8
    static let radiusSmall: CGFloat = 3
    static let radiusKey: CGFloat = 10
    /// Tracking on uppercase micro-labels.
    static let tracking: CGFloat = 0.6
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }

    /// A colour that follows the system appearance.
    ///
    /// Built from `NSColor(name:dynamicProvider:)` rather than an asset
    /// catalogue so the whole palette stays readable in one file.
    init(_ name: String, light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: NSColor.Name(name)) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

// MARK: - Shared components

/// A titled panel, the unit the original groups its controls into.
///
/// `fills` makes the panel take all the height it is offered and pin its
/// content to the top. Every page is built from panels that either fill or
/// hug, and a row is sized by its filling members — that is what keeps the
/// window from ending in a large empty rectangle.
struct Panel<Content: View>: View {
    let title: String
    /// The plate code silk-screened on the header — `01`, `04`, and so on.
    /// Gives an operator something unambiguous to point at.
    var plate: String? = nil
    /// Function marker. A short bar in the header, never a fill.
    var mark: Color? = nil
    /// Optional short status, right-aligned in the header.
    var accessory: String? = nil
    /// Colour for the accessory, for when it carries a state.
    var accessoryColor: Color = DS.C.textTertiary
    var spacing: CGFloat = DS.S.sm
    var fills: Bool = false
    /// Set when the panel's own content already stretches, so no spacer is
    /// added under it.
    var contentFills: Bool = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            if !title.isEmpty {
                // Same header as the Bench cards: orange plate chip, mono title.
                HStack(alignment: .center, spacing: DS.S.sm) {
                    if let plate {
                        Text(plate)
                            .font(.system(size: 9, weight: .heavy, design: .monospaced))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(mark ?? DS.C.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                    Text(title)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(DS.C.textTertiary)
                        .textCase(.uppercase)
                        .kerning(1.6)
                    Spacer(minLength: DS.S.sm)
                    if let accessory {
                        Text(accessory)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(accessoryColor)
                    }
                }
            }
            content
            if fills && !contentFills { Spacer(minLength: 0) }
        }
        .padding(DS.S.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxHeight: fills ? .infinity : nil, alignment: .top)
        .modifier(PanelSurface())
    }
}

/// Panel surface: a solid card with a thin border.
struct PanelSurface: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            .background(DS.C.panel)
            .clipShape(shape)
            .overlay(shape.strokeBorder(DS.C.border, lineWidth: 1))
    }
}

/// The app's own button: a small dark key with a mono legend, orange when it
/// is the main action. Set once on the root, so every button that has no
/// style of its own gets it instead of the stock grey macOS bezel.
struct PlateauButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        PlateauButtonBody(configuration: configuration, prominent: prominent, enabled: enabled)
    }
}

/// The body of a Plateau button; a view of its own so it can know when the
/// mouse is over it (border warms to orange, owner 21 Oct).
private struct PlateauButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    let enabled: Bool
    @State private var over = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        configuration.label
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .lineLimit(1)
            .foregroundStyle(prominent ? Color.black : DS.C.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(prominent ? DS.C.accent : DS.C.raised, in: shape)
            .overlay(shape.strokeBorder(prominent ? Color.clear : (over && enabled ? DS.C.accent.opacity(0.7) : DS.C.border), lineWidth: 1))
            .brightness(over && enabled && !configuration.isPressed ? 0.03 : 0)
            .onHover { over = $0 }
            .animation(.easeOut(duration: 0.15), value: over)
            .shadow(color: prominent ? DS.C.accent.opacity(configuration.isPressed ? 0 : 0.25) : .clear, radius: 8, y: 2)
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(shape)
    }
}

/// Registration ticks at the corners of a plate.
///
/// Four short marks instead of a heavier outline. They read as a machined
/// panel rather than a card, and they do it without adding contrast that
/// would compete with the data inside.
struct CornerTicks: View {
    var length: CGFloat = 7
    var inset: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            Path { p in
                for (x, sx) in [(inset, 1.0), (w - inset, -1.0)] {
                    for (y, sy) in [(inset, 1.0), (h - inset, -1.0)] {
                        p.move(to: CGPoint(x: x, y: y))
                        p.addLine(to: CGPoint(x: x + length * sx, y: y))
                        p.move(to: CGPoint(x: x, y: y))
                        p.addLine(to: CGPoint(x: x, y: y + length * sy))
                    }
                }
            }
            .stroke(DS.C.textTertiary.opacity(0.35), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}

/// A labelled group inside a panel, so several related things can share one
/// box instead of each getting its own.
///
/// The first layout gave every small group its own panel. Twelve outlined
/// rectangles of different heights on one page read as clutter, not as
/// structure — which is what the original avoids by grouping hard.
struct PanelSection<Content: View>: View {
    let title: String
    var spacing: CGFloat = DS.S.sm
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            if !title.isEmpty {
                Text(title)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(DS.C.textTertiary)
                    .textCase(.uppercase)
                    .kerning(1.4)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A thin rule between sections inside a panel.
struct SectionRule: View {
    var body: some View {
        Rectangle()
            .fill(DS.C.hairline)
            .frame(height: 1)
            .padding(.vertical, DS.S.xxs)
    }
}

/// A short explanatory line.
///
/// Long paragraphs of explanation were taking more room on screen than the
/// measurements they explained. The explanation still exists — it moved to the
/// tooltip, where it is available without occupying the panel.
struct Footnote: View {
    let short: String
    let full: String

    var body: some View {
        Text(short)
            .font(DS.F.micro)
            .foregroundStyle(DS.C.textTertiary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .help(full)
    }
}

/// A measured value in a field, the way the original shows every reading.
///
/// The original sinks these into a bevelled well. The bevel is gone; the
/// idea — that a measured number sits in its own container, distinct from
/// the label naming it — is kept, because it is what makes a panel of
/// twenty readings scannable.
struct ValueDisplay: View {
    let label: String
    let value: String
    var unit: String? = nil
    var font: Font = DS.F.value
    var color: Color = DS.C.text
    var well: Color = DS.C.display
    var width: CGFloat? = nil
    /// Set when the value is not a live measurement, so it can say so.
    var note: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: DS.S.xs) {
            if !label.isEmpty {
                Text(label)
                    .font(DS.F.label)
                    .foregroundStyle(DS.C.textSecondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: DS.S.xs) {
                Text(value)
                    .font(font)
                    .foregroundStyle(color)
                    .monospacedDigit()
                if let unit {
                    Text(unit)
                        .font(DS.F.body)
                        .foregroundStyle(DS.C.textSecondary)
                }
            }
            .padding(.horizontal, DS.S.sm)
            .padding(.vertical, DS.S.xs)
            .frame(width: width, alignment: .leading)
            .background(well)
            .clipShape(RoundedRectangle(cornerRadius: 2))
            if let note {
                Text(note)
                    .font(DS.F.micro)
                    .foregroundStyle(DS.C.textTertiary)
            }
        }
    }
}

/// Label and value on one line, for dense lists.
struct RowReading: View {
    let label: String
    let value: String
    var color: Color = DS.C.text

    var body: some View {
        HStack(spacing: DS.S.sm) {
            Text(label)
                .font(DS.F.body)
                .foregroundStyle(DS.C.textSecondary)
            Spacer(minLength: DS.S.sm)
            Text(value)
                .font(DS.F.value)
                .foregroundStyle(color)
                .monospacedDigit()
        }
    }
}

/// A dash. Used everywhere a value is not known.
///
/// `RULES.md` §5: never fabricate a number. An empty field that says so is
/// better than a plausible-looking invention, because an invention cannot be
/// told apart from a measurement.
let unknownValue = "—"


/// A small "i": click it for one or two plain sentences on what a number
/// means (IDEAS N27, owner 2026-10-20: "I am not a physicist or electrician").
struct InfoTip: View {
    let text: String
    @State private var shown = false
    init(_ text: String) { self.text = text }
    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(DS.C.textTertiary)
        }
        .buttonStyle(.plain)
        .help(text)
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(width: 280, alignment: .leading)
        }
    }
}

/// A dot that pulses through Core Animation, not SwiftUI frames (21 Oct
/// audit): every SwiftUI animation tick re-laid out the whole window. The
/// view watches its own event clock with a small AppKit timer (10 Hz, no
/// layout) and starts one layer animation per new event. Earlier it waited for
/// SwiftUI to hand in a new date, which SwiftUI skipped after the first
/// draw: the Workshop lamps blinked once and stopped (owner, 21 Oct).
struct LayerPulse: NSViewRepresentable {
    enum Kind { case ring, flash }
    let kind: Kind
    let color: Color
    var idle: Color = .clear
    /// Time of the latest event (a reply, a command sent).
    let source: () -> Date
    var size: CGFloat = 7

    func makeNSView(context: Context) -> Host {
        let v = Host(frame: NSRect(x: 0, y: 0, width: size * 3, height: size * 3))
        v.wantsLayer = true
        v.configure(self)
        return v
    }
    func updateNSView(_ v: Host, context: Context) { v.configure(self) }

    final class Host: NSView {
        private var spec: LayerPulse?
        private var timer: Timer?
        private var last = Date.distantPast
        private let ring = CALayer(), dot = CALayer()

        func configure(_ s: LayerPulse) {
            spec = s
            if dot.superlayer == nil, let root = layer {
                for l in [ring, dot] {
                    l.bounds = CGRect(x: 0, y: 0, width: s.size, height: s.size)
                    l.cornerRadius = s.size / 2
                    root.addSublayer(l)
                }
                ring.borderWidth = 1.2; ring.opacity = 0
                last = s.source()          // no flash for an old event on first show
            }
            paint()
        }

        override func layout() { super.layout(); paint() }
        override func viewDidChangeEffectiveAppearance() { paint() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            timer?.invalidate(); timer = nil
            guard window != nil else { return }
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
            t.tolerance = 0.03
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }

        private func colors() -> (CGColor, CGColor) {
            guard let s = spec else { return (NSColor.clear.cgColor, NSColor.clear.cgColor) }
            var c = NSColor(s.color).cgColor, i = NSColor(s.idle).cgColor
            effectiveAppearance.performAsCurrentDrawingAppearance { c = NSColor(s.color).cgColor; i = NSColor(s.idle).cgColor }
            return (c, i)
        }

        private func paint() {
            guard let s = spec else { return }
            let (c, i) = colors()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            ring.position = center; dot.position = center
            ring.borderColor = c
            dot.backgroundColor = s.kind == .ring ? c : i
            CATransaction.commit()
        }

        private func tick() {
            guard let s = spec else { return }
            let t = s.source()
            guard t > last else { return }
            last = t
            guard Date().timeIntervalSince(t) < 1.5 else { return }
            let (c, i) = colors()
            switch s.kind {
            case .ring:
                let scale = CABasicAnimation(keyPath: "transform.scale")
                scale.fromValue = 1; scale.toValue = 2.4
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.55; fade.toValue = 0
                let g = CAAnimationGroup(); g.animations = [scale, fade]
                g.duration = 0.9; g.timingFunction = CAMediaTimingFunction(name: .easeOut)
                g.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 24)
                ring.add(g, forKey: "pulse")
            case .flash:
                let a = CABasicAnimation(keyPath: "backgroundColor")
                a.fromValue = c; a.toValue = i; a.duration = 0.3
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 24)
                dot.add(a, forKey: "flash")
                dot.shadowColor = c; dot.shadowRadius = 5
                let sh = CABasicAnimation(keyPath: "shadowOpacity")
                sh.fromValue = 0.8; sh.toValue = 0; sh.duration = 0.3
                dot.add(sh, forKey: "glow")
            }
        }

        deinit { timer?.invalidate() }
    }
}
