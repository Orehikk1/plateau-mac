import SwiftUI
import AppKit

/// LAB log (owner 2026-10-22: "add logs in LAB to be able to check always").
/// What the app and the two machines did, in plain words, newest first:
/// commands sent, stops and their reason, charger and load on/off, pack
/// plugged in or unplugged, charges and tests saved. Read from the live
/// telemetry file (its last few MB) and the saved charges and tests, so it
/// needs nothing new written anywhere.
struct LogEntry: Identifiable {
    enum Kind { case command, stop, charger, load, pack, saved }
    let id = UUID()
    let time: Date
    let kind: Kind
    let text: String
}

enum LabLog {
    /// Plain names of the wire commands this app sends.
    static func commandName(_ c: String) -> String {
        switch c {
        case "LE": return tr("charger on")
        case "LA": return tr("charger off")
        case "SSA33": return tr("load on")
        case "SSA32": return tr("load off")
        case "STA": return tr("load ready")
        case "MRE": return tr("reanimation start")
        case "MRA": return tr("reanimation stop")
        case "R2": return tr("read cells")
        case "R3", "R4": return tr("read charger info")
        default: return ""
        }
    }

    /// Builds the log off the main thread. `tests` are (end time, serial, Ah).
    static func load(tests: [(Date, String, Double)]) async -> [LogEntry] {
        await Task.detached(priority: .utility) { () -> [LogEntry] in
            var out: [LogEntry] = []
            let iso = ISO8601DateFormatter()
            for line in tailLines(Telemetry.logURL, bytes: 4_000_000) {
                guard let data = line.data(using: .utf8),
                      let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let ts = d["t"] as? String, let t = iso.date(from: ts) else { continue }
                if let ev = d["event"] as? String {
                    if ev == "command", let c = d["command"] as? String {
                        // The poll loop's own reads are not in the file; R2 here = asked by hand.
                        let name = commandName(c)
                        out.append(LogEntry(time: t, kind: .command, text: name.isEmpty ? c : "\(c) · \(name)"))
                    } else if ev == "stop" {
                        let by = (d["by"] as? String) ?? ""
                        let who = by == "supervision" ? tr("safety / cutoff") : (by == "command" ? tr("button") : by)
                        out.append(LogEntry(time: t, kind: .stop, text: tr("Stopped") + " (\(who)): " + ((d["reason"] as? String) ?? "")))
                    }
                    continue
                }
                track(d, t, &out)
            }
            // Saved charges
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            if let urls = try? FileManager.default.contentsOfDirectory(at: ChargeTracker.folder, includingPropertiesForKeys: nil) {
                for u in urls {
                    guard let r = try? dec.decode(ChargeRecord.self, from: Data(contentsOf: u)) else { continue }
                    let who = r.serial.isEmpty ? tr("no serial") : r.serial
                    out.append(LogEntry(time: r.endedAt, kind: .saved,
                                        text: String(format: tr("Charge saved · %@ · %@ · %.2f Ah in (est.)"), who,
                                                     r.endedFull ? tr("full") : tr("stopped before full"), r.ahInEstimate)))
                }
            }
            for (t, serial, ah) in tests {
                out.append(LogEntry(time: t, kind: .saved, text: String(format: tr("Test saved · %@ · %.2f Ah"), serial.isEmpty ? tr("no serial") : serial, ah)))
            }
            out.sort { $0.time > $1.time }
            return Array(out.prefix(400))
        }.value
    }

    // State changes seen in the frames. Kept in statics: one load at a time.
    nonisolated(unsafe) private static var charger: Bool?
    nonisolated(unsafe) private static var loadOn: Bool?
    nonisolated(unsafe) private static var packSeen: Bool?
    nonisolated(unsafe) private static var packRun = 0

    private static func track(_ d: [String: Any], _ t: Date, _ out: inout [LogEntry]) {
        let v = d["sss_pack_v"] as? Double
        if let c = d["charger_engaged"] as? Bool {
            if let was = charger, was != c {
                out.append(LogEntry(time: t, kind: .charger,
                                    text: (c ? tr("Charger on") : tr("Charger off")) + (v.map { String(format: " · %.1f V", $0) } ?? "")))
            }
            charger = c
        }
        if let l = d["load_commanded_on"] as? Bool {
            if let was = loadOn, was != l {
                out.append(LogEntry(time: t, kind: .load, text: l ? tr("Load on (2 A)") : tr("Load off")))
            }
            loadOn = l
        }
        // Pack present = SSS gives a voltage; three frames in a row before
        // it counts, so a single missed reading is not an "unplug".
        let present = (v ?? 0) > 20
        if present == packSeen { packRun = 0 } else {
            packRun += 1
            if packRun >= 3 {
                if packSeen != nil {
                    out.append(LogEntry(time: t, kind: .pack,
                                        text: present ? String(format: tr("Pack connected · %.1f V"), v ?? 0) : tr("No pack voltage (unplugged or cable off)")))
                }
                packSeen = present; packRun = 0
            }
        }
    }

    /// The last `bytes` of a file as whole lines.
    private static func tailLines(_ url: URL, bytes: Int) -> [String] {
        charger = nil; loadOn = nil; packSeen = nil; packRun = 0
        guard let h = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        try? h.seek(toOffset: start)
        guard let data = try? h.readToEnd(), let s = String(data: data, encoding: .utf8) else { return [] }
        var lines = s.components(separatedBy: "\n")
        if start > 0, !lines.isEmpty { lines.removeFirst() }   // cut mid-line
        return lines
    }
}

/// The LAB card.
struct LabLogPanel: View {
    @ObservedObject private var library = BatteryLibrary.shared
    @State private var entries: [LogEntry] = []
    @State private var loading = false

    var body: some View {
        Panel(title: tr("Log · what happened"), plate: "L4", mark: DS.C.markSystem) {
            Text(tr("Use it when something stopped and you want to know why, or to see when a pack was charged, tested or unplugged."))
                .font(.system(size: 11, weight: .medium)).foregroundStyle(DS.C.accent)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(loading ? tr("Loading…") : tr("Refresh")) { reload() }.disabled(loading)
                Button(tr("Open log folder")) { NSWorkspace.shared.open(Telemetry.folder) }
                Spacer()
                Text(String(format: tr("%d entries · newest first"), entries.count)).font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(entries) { e in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(Self.time(e.time)).font(.system(size: 11, design: .monospaced)).foregroundStyle(DS.C.textTertiary)
                                .frame(width: 128, alignment: .leading)
                            Text(Self.tag(e.kind)).font(.system(size: 9, weight: .bold, design: .monospaced)).kerning(1)
                                .foregroundStyle(Self.color(e.kind)).frame(width: 64, alignment: .leading)
                            Text(e.text).font(.system(size: 11.5)).foregroundStyle(e.kind == .stop ? DS.C.accent : DS.C.text)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .frame(height: 240)
        }
        .onAppear { if entries.isEmpty { reload() } }
    }

    private func reload() {
        loading = true
        let tests = library.tests.filter { !$0.wasReplay }.map { ($0.endedAt, $0.serial, $0.ahTotal) }
        Task {
            entries = await LabLog.load(tests: tests)
            loading = false
        }
    }

    private static let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "dd.MM. HH:mm:ss"; return f }()
    static func time(_ d: Date) -> String { fmt.string(from: d) }

    static func tag(_ k: LogEntry.Kind) -> String {
        switch k {
        case .command: return tr("SENT")
        case .stop: return tr("STOP")
        case .charger: return tr("CHARGER")
        case .load: return tr("LOAD")
        case .pack: return tr("PACK")
        case .saved: return tr("SAVED")
        }
    }

    static func color(_ k: LogEntry.Kind) -> Color {
        switch k {
        case .command: return DS.C.textSecondary
        case .stop: return DS.C.alarm
        case .charger: return DS.C.markCharger
        case .load: return DS.C.markLoad
        case .pack: return DS.C.markSystem
        case .saved: return DS.C.markRecord
        }
    }
}
