import SwiftUI
import AppKit

/// Backing up and restoring the pack library (IDEAS N18, 2026-10-19).
///
/// Everything Plateau knows lives in ~/Documents/SL-SS Mac, not in the app,
/// so a new Mac or a fresh install starts empty. A backup is one ZIP with the
/// tests, charges, reports and stickers (the live log and old recordings are
/// left out: they are large and only for debugging).
///
/// - File ▸ Back Up Library… saves the ZIP wherever the user chooses.
/// - File ▸ Restore Backup… merges a ZIP back in. Nothing is deleted; when a
///   file exists on both sides the newer one is kept.
/// - Optional weekly backup to iCloud Drive/Plateau, only if iCloud Drive is on.
/// - On a Mac with an empty library and a backup in iCloud Drive, Plateau
///   offers to restore it at launch.
enum Backup {
    static let parts = ["Library", "Charges", "Reports", "Labels"]
    static let manifestName = "plateau-backup.json"

    static var dataRoot: URL { BatteryLibrary.folder.deletingLastPathComponent() }

    /// iCloud Drive's folder for Plateau, or nil when iCloud Drive is off.
    static var iCloudFolder: URL? {
        let drive = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard FileManager.default.fileExists(atPath: drive.path) else { return nil }
        return drive.appendingPathComponent("Plateau", isDirectory: true)
    }

    static var defaultName: String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return "Plateau-backup-\(f.string(from: Date())).zip"
    }

    // MARK: Make

    /// Writes the ZIP. Returns the number of tests in it.
    @discardableResult
    static func make(to zip: URL) throws -> Int {
        let fm = FileManager.default
        let present = parts.filter { fm.fileExists(atPath: dataRoot.appendingPathComponent($0).path) }
        let tests = (try? fm.contentsOfDirectory(atPath: BatteryLibrary.folder.path).filter { $0.hasSuffix(".json") }.count) ?? 0
        let manifest: [String: Any] = ["app": "Plateau", "made": ISO8601DateFormatter().string(from: Date()),
                                       "tests": tests, "parts": present]
        let m = dataRoot.appendingPathComponent(manifestName)
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted]).write(to: m)
        defer { try? fm.removeItem(at: m) }
        try? fm.removeItem(at: zip)
        try fm.createDirectory(at: zip.deletingLastPathComponent(), withIntermediateDirectories: true)
        try run("/usr/bin/zip", ["-r", "-q", "-y", zip.path, manifestName] + present, cwd: dataRoot)
        return tests
    }

    // MARK: Restore

    struct Result { var added = 0; var updated = 0; var kept = 0 }

    /// Merges a backup ZIP into the data folder.
    static func restore(from zip: URL) throws -> Result {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("plateau-restore-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, tmp.path], cwd: tmp)
        guard fm.fileExists(atPath: tmp.appendingPathComponent(manifestName).path) else {
            throw NSError(domain: "Plateau", code: 1, userInfo: [NSLocalizedDescriptionKey: "This ZIP is not a Plateau backup."])
        }
        var r = Result()
        for part in parts {
            let src = tmp.appendingPathComponent(part)
            guard let e = fm.enumerator(at: src, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey]) else { continue }
            for case let f as URL in e {
                guard (try? f.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                // /var and /private/var are the same folder; compare resolved paths,
                // and only ever write inside one of the four known parts.
                let base = tmp.resolvingSymlinksInPath().path + "/"
                let full = f.resolvingSymlinksInPath().path
                guard full.hasPrefix(base) else { continue }
                let rel = String(full.dropFirst(base.count))
                guard rel.hasPrefix(part + "/"), !rel.contains("../") else { continue }
                let dst = dataRoot.appendingPathComponent(rel)
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: dst.path) {
                    let a = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let b = (try? dst.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    if a > b.addingTimeInterval(2) { try fm.removeItem(at: dst); try fm.copyItem(at: f, to: dst); r.updated += 1 } else { r.kept += 1 }
                } else {
                    try fm.copyItem(at: f, to: dst); r.added += 1
                }
            }
        }
        return r
    }

    // MARK: Weekly backup to iCloud Drive

    static var autoEnabled: Bool { UserDefaults.standard.bool(forKey: "autoBackup") }

    /// Runs at launch: one backup a week into iCloud Drive/Plateau, newest five kept.
    static func autoBackupIfDue() {
        guard autoEnabled, let dir = iCloudFolder else { return }
        let last = UserDefaults.standard.object(forKey: "lastAutoBackup") as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 7 * 86400 else { return }
        DispatchQueue.global(qos: .utility).async {
            guard (try? make(to: dir.appendingPathComponent(defaultName))) != nil else { return }
            UserDefaults.standard.set(Date(), forKey: "lastAutoBackup")
            let old = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasPrefix("Plateau-backup-") }.sorted { $0.lastPathComponent > $1.lastPathComponent }
            for f in old.dropFirst(5) { try? FileManager.default.removeItem(at: f) }
        }
    }

    /// The newest backup in iCloud Drive, if any.
    static var latestInICloud: URL? {
        guard let dir = iCloudFolder else { return nil }
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("Plateau-backup-") && $0.pathExtension == "zip" }
            .max { $0.lastPathComponent < $1.lastPathComponent }
    }

    // MARK: UI

    @MainActor static func backUpWithPanel() {
        let p = NSSavePanel()
        p.title = "Back Up Plateau Library"
        p.nameFieldStringValue = defaultName
        p.allowedContentTypes = [.zip]
        if let dir = iCloudFolder { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); p.directoryURL = dir }
        guard p.runModal() == .OK, let url = p.url else { return }
        do {
            let n = try make(to: url)
            tell("Backup saved", "\(n) tests, with charges, reports and stickers, in \(url.lastPathComponent).")
        } catch { tell("Backup failed", error.localizedDescription) }
    }

    @MainActor static func restoreWithPanel() {
        let p = NSOpenPanel()
        p.title = "Restore Plateau Backup"
        p.allowedContentTypes = [.zip]
        p.directoryURL = iCloudFolder
        guard p.runModal() == .OK, let url = p.url else { return }
        restore(url)
    }

    @MainActor static func restore(_ url: URL) {
        do {
            let r = try restore(from: url)
            BatteryLibrary.shared.reload()
            tell("Backup restored", "\(r.added) files added, \(r.updated) updated, \(r.kept) already here and kept. Nothing was deleted.")
        } catch { tell("Restore failed", error.localizedDescription) }
    }

    /// At launch on a Mac with no tests yet: offer the newest iCloud Drive backup.
    @MainActor static func offerRestoreIfEmpty() {
        let tests = (try? FileManager.default.contentsOfDirectory(atPath: BatteryLibrary.folder.path).filter { $0.hasSuffix(".json") }) ?? []
        guard tests.isEmpty, let zip = latestInICloud else { return }
        let a = NSAlert()
        a.messageText = "Restore your packs?"
        a.informativeText = "This Mac has no tests yet. A Plateau backup was found in iCloud Drive: \(zip.lastPathComponent)."
        a.addButton(withTitle: "Restore")
        a.addButton(withTitle: "Not Now")
        if a.runModal() == .alertFirstButtonReturn { restore(zip) }
    }

    @MainActor private static func tell(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal()
    }

    private static func run(_ tool: String, _ args: [String], cwd: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.currentDirectoryURL = cwd
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw NSError(domain: "Plateau", code: Int(p.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "\(URL(fileURLWithPath: tool).lastPathComponent) failed (\(p.terminationStatus))."])
        }
    }
}

/// File menu items for backup (IDEAS N18).
struct BackupCommands: Commands {
    @AppStorage("autoBackup") private var autoBackup = false

    var body: some Commands {
        CommandGroup(after: .saveItem) {
            Divider()
            Button("Back Up Library…") { Backup.backUpWithPanel() }
                .keyboardShortcut("b", modifiers: [.command, .shift])
            Button("Restore Backup…") { Backup.restoreWithPanel() }
            Toggle("Weekly Backup to iCloud Drive", isOn: $autoBackup)
                .disabled(Backup.iCloudFolder == nil)
        }
    }
}
