import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The pages, named and ordered as the original names and orders them — with
/// one addition.
///
/// German captions are kept as subtitles rather than as the labels
/// themselves. An operator moving over from the Windows app can map the two at
/// a glance, and nobody has to read German to use this.
///
/// `Library` is not in the original. It is the one page here that the Windows
/// app has no equivalent for: it keeps every finished test so a pack can be
/// compared against its own past. Its subtitle is marked so nobody mistakes it
/// for something recovered from the vendor.
enum Page: String, CaseIterable, Identifiable {
    case control = "Control"
    case discharge = "Discharge"
    case report = "Report"
    case table = "Table"
    case cells = "Cells"
    case library = "Library"
    case system = "System"
    case bench = "Bench"

    var id: String { rawValue }

    /// Plain English subtitle under each Workshop tab. These were the
    /// original program's German page names until 21 Oct (owner: no German
    /// on the English screen).
    var original: String {
        switch self {
        case .control: return "charger · load · reanimation"
        case .discharge: return "the full test"
        case .report: return "result of the test"
        case .table: return "minute by minute"
        case .cells: return "23 cells · new"
        case .library: return "archive · new"
        case .system: return "raw data"
        case .bench: return "Plateau · new"
        }
    }
}
/// Plateau 2.0 rooms. Bench is everyday work, Pack is the history of every
/// pack, Workshop holds the original program's detailed pages unchanged.
enum Room: String, CaseIterable, Identifiable {
    case bench = "Bench"
    case pack = "Pack"
    case workshop = "Workshop"
    case lab = "Lab"
    var id: String { rawValue }
    var subtitle: String {
        switch self {
        case .bench: return "charge · test · result"
        case .pack: return "history of every pack"
        case .workshop: return "the original's pages"
        case .lab: return "testing"
        }
    }
    static let workshopPages: [Page] = [.control, .discharge, .report, .table, .cells, .system]
}

struct RootView: View {
    /// Owned by the app, not the window, so closing the window does not drop
    /// the serial link in the middle of a test (the menu-bar view keeps it).
    @ObservedObject var device: DeviceController
    @ObservedObject var session: TestSession
    @ObservedObject var alerts: PhoneAlerts
    @ObservedObject var charge: ChargeTracker
    @State private var wasFull = false
    @State private var wasConnected = false

    /// Initial page, so a screen can be opened directly for verification:
    ///   open "SL-SS Mac.app" --args -screen discharge
    /// macOS folds `-key value` launch arguments into UserDefaults, which is
    /// what actually works through `open` — a bare `--flag` is not passed
    /// through reliably.
    @State private var page: Page = {
        let name = UserDefaults.standard.string(forKey: "screen")?.lowercased()
        return Room.workshopPages.first { $0.rawValue.lowercased() == name } ?? .control   // bench/library are rooms, not Workshop pages
    }()
    /// Tab order, dragged by the owner, remembered between launches.
    @AppStorage("roomOrder") private var roomOrder = "Bench,Pack,Workshop"
    @AppStorage("workshopOrder") private var workshopOrder = ""
    @State private var dragging: String?
    @AppStorage("hideWelcome") private var hideWelcome = false
    @State private var welcomeChecked = false
    @State private var welcoming = false
    @State private var langTick = 0


    private var rooms: [Room] {
        let names = roomOrder.split(separator: ",").map(String.init)
        let ordered = names.compactMap { Room(rawValue: $0) }
        return ordered + Room.allCases.filter { !ordered.contains($0) }
    }

    private var workshopPages: [Page] {
        let names = workshopOrder.split(separator: ",").map(String.init)
        let ordered = names.compactMap { Page(rawValue: $0) }.filter { Room.workshopPages.contains($0) }
        return ordered + Room.workshopPages.filter { !ordered.contains($0) }
    }

    @State private var room: Room = {
        let name = UserDefaults.standard.string(forKey: "screen")?.lowercased() ?? "bench"
        if name == "bench" { return .bench }
        if name == "library" || name == "pack" { return .pack }
        if name == "lab" { return .lab }
        return Page.allCases.contains { $0.rawValue.lowercased() == name } ? .workshop : .bench
    }()

    /// Dev only: `-snapshot /path.png` draws the main window into a PNG after
    /// 5 s and quits, so screens can be checked while the Mac is locked.
    private func snapshotIfAsked() {
        guard let path = UserDefaults.standard.string(forKey: "snapshot"), !path.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            NSApp.windows.filter { $0.contentView != nil }.max(by: { $0.frame.width < $1.frame.width })?
                .setContentSize({
                    // Dev: -snapSize 1470x860 to check small screens.
                    let p = (UserDefaults.standard.string(forKey: "snapSize") ?? "").split(separator: "x").compactMap { Double($0) }
                    return p.count == 2 ? NSSize(width: p[0], height: p[1]) : NSSize(width: 1600, height: 1040)
                }())
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            let main = NSApp.windows.filter({ $0.contentView != nil }).max(by: { $0.frame.width < $1.frame.width })
            guard let v = (main?.attachedSheet ?? main)?.contentView,
                  let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { NSApp.terminate(nil); return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            NSApp.terminate(nil)
        }
    }

    var body: some View {
        Group {
            if welcoming {
                WelcomeView { endWelcome() }
                    .clipShape(RoundedRectangle(cornerRadius: 22))
            } else {
                VStack(spacing: 0) {
                    header.fixedSize(horizontal: false, vertical: true)
                    tabBar.fixedSize(horizontal: false, vertical: true)
                    Divider().overlay(DS.C.border)
                    content
                    statusStrip.fixedSize(horizontal: false, vertical: true)
                }
                .frame(minWidth: 1180, minHeight: 600)
                .background(DS.C.bg)
            }
        }
        .tint(DS.C.accent)
        .buttonStyle(PlateauButtonStyle())
        .id(langTick)
        .onReceive(NotificationCenter.default.publisher(for: .showWelcome)) { _ in presentWelcome() }
        .onAppear {
            if !hideWelcome && !welcomeChecked {
                welcomeChecked = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { presentWelcome() }
            }
            device.start()
            autoStartReplayIfAsked()
            snapshotIfAsked()
        }
        .onReceive(session.$archived) { test in
            guard let t = test else { return }
            let serial = t.serial.isEmpty ? "unknown pack" : "Pack \(t.serial)"
            let low = t.minCellVolts.map { String(format: ", lowest cell %.2f V", $0) } ?? ""
            alerts.send("done", title: String(format: "%@ done: %.2f Ah, %.0f Wh", serial, t.ahTotal, t.wattHours),
                        notes: "Discharge finished and saved\(low).")
        }
        .onReceive(session.$notArchivedReason) { reason in
            guard let reason else { return }
            alerts.send("notsaved", title: "Run NOT saved", notes: reason)
        }
        .onReceive(device.$stopReason) { reason in
            guard let reason else { return }
            alerts.send("stop", title: "Safety stop", notes: reason)
        }
        .onReceive(device.$link) { link in
            if link.isConnected { wasConnected = true; return }
            if wasConnected, case .failed = link {
                alerts.send("cable", title: "Tester cable lost", notes: "No data from the SL02/SS01. The charger watchdog stops it within 15 s.")
                wasConnected = false
            }
        }
        .onReceive(device.$r1) { _ in
            charge.update(r1: device.r1, r2: device.r2, packVolts: device.packVoltage, serial: session.info.serial)
            let full = device.r1.map { $0.chargerEngaged && ($0.endOfChargeRamp ?? 0) >= 3000 } ?? false
            if full && !wasFull {
                alerts.send("full", title: "Charge full", notes: device.packVoltage.map { String(format: "Pack %.1f V. Ready to test.", $0) })
            }
            wasFull = full
            session.timeScale = device.replayTimeScale
            session.archiveCutoffVolts = device.cutoffVoltage
            session.ingest(r1: device.r1, r2: device.r2,
                           r1Cycle: device.r1Cycle, r2Cycle: device.r2Cycle,
                           loadRunning: device.isDischarging,
                           packVoltage: device.packVoltage)
        }
    }

    /// Starts a replayed discharge on launch, for verification:
    ///
    ///     open "SL-SS Mac.app" --args -screen discharge -autostart 1
    ///
    /// Deliberately refuses to do anything when real hardware is attached. A
    /// flag that could start a discharge on a real pack without anyone
    /// pressing a button has no business existing.
    private func autoStartReplayIfAsked() {
        guard UserDefaults.standard.bool(forKey: "autostart") else { return }
        Task { @MainActor in
            // The replay source can take a few seconds to come up.
            for _ in 0..<20 where !device.isSimulated {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard device.isSimulated else { return }
            device.run(.dischargeStart)
        }
    }

    /// The welcome cards use the main window itself: while they show, the
    /// window shrinks to the card and its frame and background are hidden,
    /// so only the card floats on the desktop. Restored afterwards.
    @State private var savedFrame: NSRect?

    private func presentWelcome() {
        guard let w = NSApp.windows.first(where: { $0.canBecomeMain }) else { return }
        savedFrame = w.frame
        w.styleMask.insert(.fullSizeContentView)
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { w.standardWindowButton($0)?.isHidden = true }
        w.isOpaque = false
        w.backgroundColor = .clear
        w.isMovableByWindowBackground = true
        w.contentMinSize = NSSize(width: 480, height: 560)
        welcoming = true
        let size = NSSize(width: 480, height: 560)
        let screen = w.screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        w.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height), display: true, animate: false)
    }

    private func endWelcome() {
        guard let w = NSApp.windows.first(where: { $0.canBecomeMain }) else { welcoming = false; return }
        welcoming = false
        w.titleVisibility = .visible
        w.titlebarAppearsTransparent = false
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { w.standardWindowButton($0)?.isHidden = false }
        w.isOpaque = true
        w.backgroundColor = .windowBackgroundColor
        w.isMovableByWindowBackground = false
        w.contentMinSize = NSSize(width: 1180, height: 720)
        let f = savedFrame ?? NSRect(x: 0, y: 0, width: 1500, height: 980)
        w.setFrame(f, display: true, animate: true)
    }

    // MARK: Header

    /// One top bar (owner 21 Oct: "looks like a mess"): name screen, rooms,
    /// then status on the right, all one height on one centre line.
    private var header: some View {
        HStack(alignment: .center, spacing: DS.S.md) {
            NameDisplay()
                .help(tr("Segway PT pack tester · SL02 charger and SS01 load"))
            HStack(spacing: DS.S.sm) {
                ForEach(rooms) { r in
                    roomTab(r)
                        .onDrag { dragging = r.rawValue; return NSItemProvider(object: r.rawValue as NSString) }
                        .onDrop(of: [UTType.text], delegate: ReorderDrop(item: r.rawValue, dragging: $dragging,
                                                                        order: rooms.map(\.rawValue)) { roomOrder = $0.joined(separator: ",") })
                }
            }
            Spacer(minLength: DS.S.md)
            connectionBadge
            MotionToggle()
            LanguagePicker { langTick += 1 }
                .frame(height: Self.chipHeight)
                .padding(.horizontal, 10)
                .glassSurface(Capsule())
            Text(tr("DBC Customs"))
                .font(DS.F.label)
                .foregroundStyle(DS.C.textSecondary)
                .padding(.horizontal, 12)
                .frame(height: Self.chipHeight)
                .glassSurface(Capsule())
        }
        .padding(.horizontal, DS.S.md)
        .padding(.vertical, 10)
        .background(DS.C.panel)
    }

    /// Height of every top-bar element: name screen, room keys, status chips.
    static let barHeight: CGFloat = 46
    static let chipHeight: CGFloat = 30

    /// Replay is called replay, in the header, always.
    ///
    /// Without hardware the app replays real captured traffic so every screen
    /// and control stays usable. Replayed values must never be mistakable for
    /// live readings, which is why this sits at the top of the window rather
    /// than in a corner.
    private var connectionBadge: some View {
        let simulated = device.isSimulated
        let connected = device.link.isConnected
        let tone = simulated ? DS.C.warning : (connected ? DS.C.ok : DS.C.alarm)
        let text = simulated ? tr("REPLAY — not live hardware")
                             : (connected ? tr("Connected") : tr("No device"))
        return HStack(spacing: DS.S.xs) {
            HeartbeatDot(tone: tone, live: connected && !simulated)
            Text(text).font(DS.F.label).foregroundStyle(tone)
        }
        .padding(.horizontal, 12)
        .frame(height: Self.chipHeight)
        .glassSurface(Capsule(), tint: tone.opacity(0.18))
    }

    // MARK: Tabs

    /// Under the top bar only in the Workshop: its page row.
    @ViewBuilder
    private var tabBar: some View {
        if room == .workshop {
            HStack(spacing: 4) {
                ForEach(workshopPages) { p in
                    tab(p)
                        .onDrag { dragging = p.rawValue; return NSItemProvider(object: p.rawValue as NSString) }
                        .onDrop(of: [UTType.text], delegate: ReorderDrop(item: p.rawValue, dragging: $dragging,
                                                                        order: workshopPages.map(\.rawValue)) { workshopOrder = $0.joined(separator: ",") })
                }
            }
            .padding(4)
            .glassSurface(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, DS.S.md)
            .padding(.bottom, DS.S.sm)
            .background(DS.C.panel)
        }
    }

    private func roomTab(_ r: Room) -> some View {
        let selected = room == r
        return Button { room = r } label: {
            VStack(alignment: .leading, spacing: 1) {
                // One line each, in every language (RU "МАСТЕРСКАЯ" wrapped
                // onto two lines, 23 Oct): shrink a little before wrapping.
                Text(tr(r.rawValue).uppercased())
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .kerning(2)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Text(tr(r.subtitle))
                    .font(DS.F.micro)
                    .opacity(0.7)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? DS.C.keyLegendInverse : DS.C.keyLegend)
            .padding(.horizontal, DS.S.lg)
            .frame(minWidth: 132, minHeight: Self.barHeight, maxHeight: Self.barHeight, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .modifier(ChromeKey(selected: selected, radius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(r.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func tab(_ p: Page) -> some View {
        let selected = page == p
        let index = (workshopPages.firstIndex(of: p) ?? 0) + 1
        return Button {
            page = p
        } label: {
            HStack(spacing: DS.S.sm) {
                Text(String(format: "%02d", index))
                    .font(DS.F.plate)
                    .foregroundStyle(selected ? DS.C.keyLegendInverse.opacity(0.6) : DS.C.textTertiary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(tr(p.rawValue))
                        .font(DS.F.key)
                        .kerning(0.4)
                    Text(tr(p.original))
                        .font(DS.F.micro)
                        .opacity(selected ? 0.6 : 1)
                        .foregroundStyle(selected ? DS.C.keyLegendInverse : DS.C.textTertiary)
                }
            }
            .foregroundStyle(selected ? DS.C.keyLegendInverse : DS.C.keyLegend)
            .padding(.horizontal, DS.S.md)
            .padding(.vertical, DS.S.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? DS.C.keyOn : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(p.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The instrument's readout line.
    ///
    /// One strip along the bottom that always says the same six things in the
    /// same places, so an operator glancing at the machine from across the
    /// bench reads state without navigating to it.
    private var statusStrip: some View {
        HStack(spacing: 0) {
            stat(tr("LINK"), device.isSimulated ? "REPLAY" : (device.link.isConnected ? "LIVE" : "NONE"),
                 device.isSimulated ? DS.C.warning : (device.link.isConnected ? DS.C.ok : DS.C.alarm))
            stat(tr("MODE"), device.r1.map { $0.chargeMode == "2A" ? "2.0 A" : "0.6 A" } ?? unknownValue)
            stat(tr("PACK"), device.packVoltage.map { String(format: "%.2f V", $0) } ?? unknownValue)
            stat(tr("LOAD"), device.isDischarging ? "RUN" : "OFF",
                 device.isDischarging ? DS.C.ok : DS.C.textSecondary)
            stat(tr("ELAPSED"), session.isRecording ? session.elapsedText : unknownValue)
            stat(tr("Ah"), session.ahToStatusRed.map { String(format: "%.2f", $0) } ?? unknownValue)
            stat(tr("CUTOFF"), String(format: "%.0f V", device.cutoffVoltage))
            Spacer(minLength: 0)
            Text(tr("DBC CUSTOMS"))
                .font(DS.F.plate)
                .kerning(1.2)
                .foregroundStyle(DS.C.textTertiary)
                .padding(.horizontal, DS.S.md)
        }
        .frame(height: 30)
        .background(DS.C.panel)
        .overlay(alignment: .top) { Rectangle().fill(DS.C.border).frame(height: 1) }
    }

    private func stat(_ label: String, _ value: String, _ tone: Color = DS.C.text) -> some View {
        HStack(spacing: DS.S.sm) {
            Text(label)
                .font(DS.F.plate)
                .kerning(0.8)
                .foregroundStyle(DS.C.textTertiary)
            Text(value)
                .font(DS.F.key)
                .foregroundStyle(tone)
        }
        .padding(.horizontal, DS.S.md)
        .frame(height: 30)
        .overlay(alignment: .trailing) { Rectangle().fill(DS.C.hairline).frame(width: 1, height: 14) }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch room {
        // Below these heights a page scrolls instead of being clipped: a 13"
        // MacBook gives about 920 pt for the whole window (owner 2026-10-20).
        case .bench: ScrollIfShort(minHeight: 900) { BenchScreen(device: device, session: session, alerts: alerts, charge: charge) }
        case .pack: ScrollIfShort(minHeight: 780) { PackScreen() }
        case .lab: ScrollIfShort(minHeight: 720) { LabScreen(device: device, session: session) }
        case .workshop:
            FitToWindow(design: CGSize(width: 1480, height: 900)) { workshopPage }
        }
    }

    @ViewBuilder
    private var workshopPage: some View {
            switch page {
            case .control:   ControlScreen(device: device, session: session)
            case .discharge: DischargeScreen(device: device, session: session)
            case .report:    ReportScreen(device: device, session: session)
            case .table:     TableScreen(device: device, session: session)
            case .cells:     CellsScreen(device: device)
            case .library:   LibraryScreen(session: session)
            case .system:    SystemScreen(device: device)
            case .bench:     BenchScreen(device: device, session: session, alerts: alerts, charge: charge)
            }
    }
}


/// Drag a tab onto another to move it there.
struct ReorderDrop: DropDelegate {
    let item: String
    @Binding var dragging: String?
    let order: [String]
    let commit: ([String]) -> Void

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != item, let from = order.firstIndex(of: d), let to = order.firstIndex(of: item) else { return }
        var o = order
        o.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        withAnimation(.easeInOut(duration: 0.18)) { commit(o) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}


extension Notification.Name {
    static let showWelcome = Notification.Name("plateau.showWelcome")
}


/// Lays a page out at its design size and scales it down to fit a smaller
/// window, so nothing is cut off or squashed (IDEAS M12). Larger windows get
/// the real extra space.
/// The link lamp. Each reply from the hardware sends one soft ring out of the
/// dot (IDEAS N25): the app breathes with the cable, and a frozen link shows
/// as a still dot. Data-driven, nothing random.
struct HeartbeatDot: View {
    let tone: Color
    let live: Bool
    var body: some View {
        // A ring per reply, run by Core Animation (see LayerPulse). The
        // parent redraws on every device update, which hands in the new date.
        LayerPulse(kind: .ring, color: tone,
                   source: { live ? TrafficClock.shared.times.received : .distantPast })
            .frame(width: 12, height: 12)
    }
}

/// Fills the space it is given; when that is shorter than the page needs,
/// the page keeps its height and scrolls, so nothing is cut off.
struct ScrollIfShort<Content: View>: View {
    let minHeight: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { g in
            if g.size.height >= minHeight {
                // Clipped and top-aligned: a page that still needs more room
                // must never draw over the tabs (seen on the Bench, 21 Oct).
                content().frame(width: g.size.width, height: g.size.height, alignment: .top).clipped()
            } else {
                ScrollView(.vertical) {
                    content().frame(width: g.size.width, height: minHeight)
                }
            }
        }
    }
}

struct FitToWindow<Content: View>: View {
    let design: CGSize
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { g in
            let k = min(1, g.size.width / design.width, g.size.height / design.height)
            content()
                .frame(width: max(g.size.width / k, design.width * (k < 1 ? 1 : 0)),
                       height: max(g.size.height / k, design.height * (k < 1 ? 1 : 0)))
                .scaleEffect(k, anchor: .topLeading)
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
    }
}


/// A room key in the header: solid orange when chosen, clear glass when not
/// (IDEAS L2).
struct ChromeKey: ViewModifier {
    let selected: Bool
    var radius: CGFloat = 12
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if selected {
            content.background(DS.C.keyOn, in: shape)
                .shadow(color: DS.C.keyOn.opacity(0.35), radius: 10, y: 3)
                .modifier(HoverLift())
        } else {
            content.glassSurface(shape, interactive: true)
                .modifier(HoverLift())
        }
    }
}

/// A key under the mouse rises a hair and brightens (owner 21 Oct: small
/// effects on interaction).
struct HoverLift: ViewModifier {
    @State private var over = false
    func body(content: Content) -> some View {
        content
            .scaleEffect(over ? 1.015 : 1)
            .brightness(over ? 0.04 : 0)
            .onHover { over = $0 }
            .animation(.easeOut(duration: 0.15), value: over)
    }
}


/// The name on a small dot-matrix screen (owner, 21 Oct): grey dots, then
/// P-L-A-T-E-A-U lights up letter by letter, stays, fades, and a heartbeat
/// trace sweeps across like a patient monitor before the name returns.
/// One 25 s cycle, all Core Animation (DotLayer): no app work per frame.
struct NameDisplay: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(Motion.key) private var motion = "full"
    private var reduceMotion: Bool { systemReduceMotion || motion == "minimal" }

    static let cycle = 25.0
    static let word = "PLATEAU"
    static let cols = word.count * 6 + 1          // 5 columns per letter + 1 gap, plus margin
    static let rows = 9                           // 7 rows of glyph + margin above and below
    static let step: CGFloat = 4.0                // pt per dot: 36 pt tall, fits the 46 pt bar

    /// Heartbeat trace: row per column (0 = top of the 9 rows), baseline row 5.
    static let ecg: [Int] = {
        var r = Array(repeating: 5, count: cols)
        func put(_ c: Int, _ v: Int) { if c >= 0 && c < cols { r[c] = v } }
        // P wave, QRS spike, T wave, then a second, smaller beat.
        put(8, 4); put(9, 4)
        put(14, 6); put(15, 1); put(16, 0); put(17, 8); put(18, 6)
        put(23, 4); put(24, 3); put(25, 4)
        put(31, 6); put(32, 2); put(33, 7)
        return r
    }()

    var body: some View {
        // Pre-rendered: the grey grid once, one picture per letter and one per
        // heartbeat column, each fading on the shared 25 s clock (~50 layers).
        PaintedLayers(token: reduceMotion ? "still" : "run") { size in layers(size) }
            .frame(width: CGFloat(Self.cols) * Self.step, height: CGFloat(Self.rows) * Self.step)
            .padding(.horizontal, 8).padding(.vertical, (RootView.barHeight - CGFloat(Self.rows) * Self.step) / 2)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.043, green: 0.047, blue: 0.051)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DS.C.border))
            .accessibilityElement().accessibilityLabel("Plateau")
    }

    private func layers(_ size: CGSize) -> [PaintedLayers.Painted] {
        let step = size.width / CGFloat(Self.cols)
        let r = step * 0.32
        let T = Self.cycle, start = CACurrentMediaTime()
        func paint(_ cells: [(Int, Int)], _ color: CGColor) -> (CGContext, CGSize) -> Void {
            { ctx, _ in
                ctx.setFillColor(color)
                for (c, row) in cells {
                    ctx.fillEllipse(in: CGRect(x: (CGFloat(c) + 0.5) * step - r, y: (CGFloat(row) + 0.5) * step - r, width: 2 * r, height: 2 * r))
                }
            }
        }
        func fade(_ values: [Double], _ keys: [Double]) -> (CALayer, CGSize) -> Void {
            { l, _ in
                let a = CAKeyframeAnimation(keyPath: "opacity")
                a.values = values; a.keyTimes = keys.map { NSNumber(value: $0) }
                a.duration = T; a.beginTime = start
                l.opacity = Float(values[0])
                l.add(calm(a, fps: 20), forKey: "fade")
            }
        }
        var all: [(Int, Int)] = []
        for c in 0..<Self.cols { for row in 0..<Self.rows { all.append((c, row)) } }
        var out: [PaintedLayers.Painted] = [.init(draw: paint(all, cgc(P.dim, 0.22)))]
        for (i, ch) in Self.word.enumerated() {
            guard let g = DotWord.glyphs[ch] else { continue }
            var cells: [(Int, Int)] = []
            for (row, line) in g.enumerated() { for (k, bit) in line.enumerated() where bit == "1" { cells.append((i * 6 + k + 1, row + 1)) } }
            if reduceMotion { out.append(.init(draw: paint(cells, cgc(P.dot)))); continue }
            let on = 0.4 + Double(i) * 0.42
            out.append(.init(draw: paint(cells, cgc(P.dot)),
                             animate: fade([0, 0, 1, 1, 0, 0], [0, on / T, (on + 0.25) / T, 19.5 / T, 20.5 / T, 1])))
        }
        guard !reduceMotion else { return out }
        let sweepStart = 20.8, sweepLen = 2.6
        let green = cgc(Color(red: 0.24, green: 0.84, blue: 0.55))
        for c in 0..<Self.cols {
            let t0 = sweepStart + sweepLen * Double(c) / Double(Self.cols)
            let a = Self.ecg[c], b = c + 1 < Self.cols ? Self.ecg[c + 1] : a
            let cells = (min(a, b)...max(a, b)).map { (c, $0) }
            out.append(.init(draw: paint(cells, green),
                             animate: fade([0, 0, 1, 0.6, 0, 0],
                                           [0, t0 / T, (t0 + 0.06) / T, (t0 + 1.4) / T, min(0.999, (t0 + 2.2) / T), 1])))
        }
        return out
    }
}


/// Full or minimal animation (owner, 21 Oct). Minimal keeps only motion that
/// shows live data: the link dot, the Workshop Send/Receive lamps, the curve.
struct MotionToggle: View {
    @AppStorage(Motion.key) private var motion = "full"
    var body: some View {
        Button {
            motion = motion == "minimal" ? "full" : "minimal"
        } label: {
            Image(systemName: motion == "minimal" ? "circle.dotted" : "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(motion == "minimal" ? DS.C.textTertiary : DS.C.accent)
                .frame(width: 34, height: RootView.chipHeight)
                .glassSurface(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(motion == "minimal" ? tr("Animations: minimal (only live data moves). Click for full.")
                                  : tr("Animations: full. Click for minimal (saves energy)."))
    }
}
