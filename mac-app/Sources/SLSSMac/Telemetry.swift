import Foundation

/// A live, append-only record of everything the serial link sees.
///
/// One JSON object per poll cycle, one per line, written to a fixed place
/// outside the app so that anything else — a terminal, a script, another
/// person — can follow a running test without this app having to display it:
///
///     ~/Documents/SL-SS Mac/live/telemetry.ndjson    every cycle, appended
///     ~/Documents/SL-SS Mac/live/snapshot.json       the current cycle only
///
/// This exists because a whole bench session was spent reading field values
/// off screenshots, one panel at a time, while a battery was on the bench and
/// the clock was running. Frames are cheap; bench time is not.
///
/// **Raw frames are kept verbatim beside the decode.** That is the point. A
/// decode that later turns out to be wrong — and on this project several have
/// been — can then be re-derived from the traffic that produced it, rather
/// than by putting another battery on the bench to measure it again.
///
/// Three rules this file follows, all of them from `RULES.md`:
///
/// - **Nothing here touches the main thread.** Writing is on its own queue,
///   and the file is opened lazily on that queue, never from an initialiser.
/// - **Nothing here can stop a test.** Every failure is swallowed. A
///   telemetry file that cannot be opened is an inconvenience; a discharge
///   that aborts because of one is a ruined measurement.
/// - **Nothing here invents a value.** A field that was not read is absent
///   from the JSON, not zero.
final class Telemetry: @unchecked Sendable {

    static let shared = Telemetry()

    private let queue = DispatchQueue(label: "sl-ss.telemetry", qos: .utility)
    private var handle: FileHandle?
    private var opened = false

    /// `~/Documents/SL-SS Mac/live`.
    ///
    /// Alongside `Library`, and in Documents for the same reason: this is the
    /// operator's own data, in a folder they can see and copy, not something
    /// buried in Application Support.
    nonisolated static var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("SL-SS Mac/live", isDirectory: true)
    }

    static var logURL: URL { folder.appendingPathComponent("telemetry.ndjson") }
    static var snapshotURL: URL { folder.appendingPathComponent("snapshot.json") }

    private init() {}

    /// Records one poll cycle.
    ///
    /// Called from the serial queue with the frame that has just been parsed.
    /// Returns immediately; the write happens on the telemetry queue.
    func record(cycle: Int,
                port: String?,
                simulated: Bool,
                loadCommandedOn: Bool,
                r1: SLSSProtocol.R1Reading?,
                r2: SLSSProtocol.R2Reading?,
                sss: SLSSProtocol.SSSReading?) {

        var o: [String: Any] = [
            "t": ISO8601DateFormatter().string(from: Date()),
            "cycle": cycle,
            "simulated": simulated,
            // What the app believes about the load, and what the charger's own
            // frame claims. These disagreed at the bench on 2026-09-05 and
            // that disagreement is the reason this file exists, so both are
            // written and neither is presented as the truth.
            "load_commanded_on": loadCommandedOn,
        ]
        if let port { o["port"] = port }

        if let r1 {
            o["r1_raw"] = r1.rawFields.joined(separator: ";")
            o["charger_engaged"] = r1.chargerEngaged
            o["charge_mode"] = r1.chargeMode
            o["sl02_temp_raw"] = r1.sl02TempRaw
            if let ramp = r1.endOfChargeRamp { o["end_of_charge_ramp"] = ramp }
            if let raw = r1.slVoltageRaw { o["sl_voltage_raw"] = raw }
            if let rated = r1.ratedCapacityMah { o["rated_capacity_mah"] = rated }
            o["reanimation_minutes"] = r1.reanimationMinutes
        }
        if let r2 {
            o["r2_raw"] = r2.rawFields.joined(separator: ";")
            o["cells_v"] = r2.cellsVolts
            o["pack_v"] = r2.packVoltage
            o["temps_raw"] = r2.tempsRaw
            if let ts = r2.systemTempRaw { o["system_temp_raw"] = ts }
        }
        if let sss {
            o["sss_raw"] = sss.rawFields.joined(separator: ";")
            // The 16-bit reading of SSS, written alongside the raw fields
            // rather than instead of them. Whether these six words are the
            // right grouping is exactly the sort of thing this file is meant
            // to let us re-decide later without another battery.
            let ints = sss.rawFields.compactMap { Int($0) }
            if ints.count >= 12 {
                o["sss_words"] = stride(from: 0, to: 12, by: 2).map { ints[$0] * 256 + ints[$0 + 1] }
            }
            if let v = sss.packVoltage { o["sss_pack_v"] = v }
        }

        queue.async { [weak self] in self?.write(o, cycle: cycle) }
    }

    /// Fields carried forward into the snapshot, with the cycle they came from.
    ///
    /// `R2` is polled about every twenty cycles, so most cycles carry no cells,
    /// no temperatures and no pack voltage. The **log** records exactly what
    /// arrived and nothing more. The **snapshot** is meant to answer "what is
    /// the state right now", so it carries the most recent value of each field
    /// along with `*_age_cycles` saying how stale it is — present and dated,
    /// rather than absent every nineteen cycles out of twenty.
    private var carried: [String: Any] = [:]
    private var carriedCycle: [String: Int] = [:]
    private static let carriedKeys = [
        "r2_raw", "cells_v", "pack_v", "temps_raw", "system_temp_raw",
        "r1_raw", "sss_raw", "sss_words",
    ]

    /// Records a command the operator sent and what came back.
    ///
    /// The poll loop only ever sends `R1`, `SSW89`, `SSS` and `R2`, so
    /// everything probed by hand — `R3`, `R4`, a raw command typed into the
    /// console — existed only in the app's on-screen log and was lost when the
    /// window closed. Those are exactly the replies worth keeping: `R3` and
    /// `R4` were unknown for the life of this project until two button presses
    /// answered them, and the answers had to be transcribed off a screenshot.
    ///
    /// Written into the same stream as the frames so a command and the pack
    /// state around it stay in one ordered record.
    func recordCommand(_ command: String, reply: String, cycle: Int) {
        let o: [String: Any] = [
            "t": ISO8601DateFormatter().string(from: Date()),
            "cycle": cycle,
            "event": "command",
            "command": command,
            "reply": reply,
        ]
        queue.async { [weak self] in
            guard let line = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]),
                  let handle = self?.ensureOpen() else { return }
            var withNewline = line
            withNewline.append(0x0A)
            try? handle.write(contentsOf: withNewline)
        }
    }

    /// Why a charge or load was stopped, and by whom (21 Oct audit: a 2-minute
    /// check on 20 Oct stopped after 4 s and the log could not say why).
    func recordStop(_ who: String, reason: String) {
        let o: [String: Any] = [
            "t": ISO8601DateFormatter().string(from: Date()),
            "event": "stop",
            "by": who,
            "reason": reason,
        ]
        queue.async { [weak self] in
            guard let line = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]),
                  let handle = self?.ensureOpen() else { return }
            var withNewline = line
            withNewline.append(0x0A)
            try? handle.write(contentsOf: withNewline)
        }
    }

    private func write(_ object: [String: Any], cycle: Int) {
        guard let line = try? JSONSerialization.data(withJSONObject: object,
                                                     options: [.sortedKeys]) else { return }

        // Snapshot first: it is a whole-file overwrite, so a reader always
        // gets a complete object even if the append below is interrupted.
        var snap = object
        for key in Self.carriedKeys {
            if let fresh = object[key] {
                carried[key] = fresh
                carriedCycle[key] = cycle
            } else if let held = carried[key] {
                snap[key] = held
                snap[key + "_age_cycles"] = cycle - (carriedCycle[key] ?? cycle)
            }
        }
        if let snapLine = try? JSONSerialization.data(withJSONObject: snap,
                                                     options: [.sortedKeys]) {
            try? snapLine.write(to: Self.snapshotURL, options: .atomic)
        }

        guard let handle = ensureOpen() else { return }
        var withNewline = line
        withNewline.append(0x0A)
        do {
            try handle.write(contentsOf: withNewline)
        } catch {
            // The file went away underneath us — the folder was moved, the
            // disk filled. Drop the handle so the next cycle reopens, and
            // otherwise carry on. A test in progress does not care.
            self.handle = nil
            self.opened = false
        }
    }

    private func ensureOpen() -> FileHandle? {
        if let handle { return handle }
        guard !opened || self.handle == nil else { return nil }
        opened = true

        let fm = FileManager.default
        try? fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let url = Self.logURL
        Self.rotateIfLarge(url)
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil)
        }
        guard let h = try? FileHandle(forWritingTo: url) else { return nil }
        // Append. Every launch continues the same file rather than starting a
        // new one, so a run that spans a restart is still one readable trace.
        _ = try? h.seekToEnd()
        handle = h
        return h
    }

    /// Keeps the live log small: over 20 MB at launch, it moves to
    /// live/archive/telemetry-<date>.ndjson and is gzipped in the background
    /// (text logs shrink about 10x). Nothing is deleted.
    static func rotateIfLarge(_ url: URL) {
        let fm = FileManager.default
        guard let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 20_000_000 else { return }
        let archive = folder.appendingPathComponent("archive", isDirectory: true)
        try? fm.createDirectory(at: archive, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd_HHmm"
        let dest = archive.appendingPathComponent("telemetry-\(f.string(from: Date())).ndjson")
        guard (try? fm.moveItem(at: url, to: dest)) != nil else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        p.arguments = ["-9", dest.path]
        try? p.run()
    }
}
