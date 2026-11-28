import SwiftUI
import AppKit

@main
struct SLSSMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var device = DeviceController()
    @StateObject private var session = TestSession()
    @StateObject private var alerts = PhoneAlerts()
    @StateObject private var charge = ChargeTracker()

    var body: some Scene {
        WindowGroup("Plateau", id: "main") {
            RootView(device: device, session: session, alerts: alerts, charge: charge)
                .frame(minWidth: 1180, minHeight: 600)   // narrower clipped the pages; short ones scroll (owner 2026-10-20)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1500, height: 980)
        .defaultPosition(.center)
        .commands {
            BackupCommands()
            CommandGroup(replacing: .help) {
                Button("Plateau User Guide") { openDoc("Plateau-User-Guide") }
                Button("Field Notes (protocol and schematics)") { openDoc("Plateau-Field-Notes") }
                Divider()
                Button("Show Welcome Again") { NotificationCenter.default.post(name: .showWelcome, object: nil) }
            }
            CommandGroup(after: .windowArrangement) {
                Button("Bring Window Back On Screen") {
                    AppDelegate.recoverOffscreenWindows(force: true)
                }
                .keyboardShortcut("0", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra {
            MenuBarPanel(device: device, session: session)
        } label: {
            MenuBarLabel(device: device, session: session)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Opens a bundled PDF from Contents/Resources.
func openDoc(_ name: String) {
    if let url = Bundle.main.url(forResource: name, withExtension: "pdf") {
        NSWorkspace.shared.open(url)
    }
}

/// Puts the window back on a screen the operator can actually reach.
///
/// macOS restores a window to the frame it last had, which is normally right —
/// including on a second display, where this app quite legitimately spends
/// most of its life. The failure case is narrower: a frame saved on a display
/// that has since been unplugged restores to coordinates no attached screen
/// covers, and the app then runs perfectly with a window nobody can find.
///
/// So this only acts when a window leaves no grabbable piece of itself on any
/// attached screen. A window sitting happily on a second monitor is left where
/// it is. There is a menu item to force it, ⇧⌘0, for when the frame is wrong
/// in some way this cannot detect.
final class AppDelegate: NSObject, NSApplicationDelegate {

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Follows the Mac's light / dark setting (owner, 19 Oct 2026: light is
        // fine, it just has to look right). Dev only: -look light|dark.
        // Dev checks: -backupTo /x.zip writes a backup and quits; -restoreFrom /x.zip merges one and quits.
        if let to = UserDefaults.standard.string(forKey: "backupTo") {
            let n = (try? Backup.make(to: URL(fileURLWithPath: to))) ?? -1
            print("backup tests:", n); exit(n >= 0 ? 0 : 1)
        }
        if let from = UserDefaults.standard.string(forKey: "restoreFrom") {
            do { let r = try Backup.restore(from: URL(fileURLWithPath: from)); print("restore added \(r.added) updated \(r.updated) kept \(r.kept)"); exit(0) }
            catch { print("restore error:", error.localizedDescription); exit(1) }
        }
        Backup.autoBackupIfDue()
        if UserDefaults.standard.string(forKey: "snapshot") == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { Backup.offerRestoreIfEmpty() }
        }
        switch UserDefaults.standard.string(forKey: "look") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        // SwiftUI builds the window, and macOS restores its frame, some time
        // after this runs — a single pass on the next run-loop turn finds no
        // windows at all. Check repeatedly over the first couple of seconds
        // and stop as soon as there is a window to judge.
        scheduleRecovery(attemptsLeft: 20)

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { _ in Self.recoverOffscreenWindows() }

        // A window can also be restored off-screen after it first appears.
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil, queue: .main
        ) { _ in Self.recoverOffscreenWindows() }
    }

    private func scheduleRecovery(attemptsLeft: Int) {
        guard attemptsLeft > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            let hadWindow = NSApp.windows.contains { $0.canBecomeMain }
            Self.recoverOffscreenWindows()
            self?.scheduleRecovery(attemptsLeft: hadWindow ? 0 : attemptsLeft - 1)
        }
    }

    static func recoverOffscreenWindows(force: Bool = false) {
        for window in NSApp.windows where window.canBecomeMain {
            guard force || !isReachable(window.frame) else { continue }
            window.setFrame(defaultFrame(for: window), display: true)
            window.makeKeyAndOrderFront(nil)
        }
        if force { NSApp.activate(ignoringOtherApps: true) }
    }

    /// Reachable means enough of the window overlaps a screen to grab it and
    /// drag it back by hand.
    private static func isReachable(_ frame: NSRect) -> Bool {
        NSScreen.screens.contains { screen in
            let overlap = screen.visibleFrame.intersection(frame)
            return overlap.width >= 120 && overlap.height >= 40
        }
    }

    private static func defaultFrame(for window: NSWindow) -> NSRect {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1500, height: 980)
        let size = NSSize(
            width: min(max(window.frame.width, 1180), visible.width - 40),
            height: min(max(window.frame.height, 720), visible.height - 40)
        )
        return NSRect(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }
}
