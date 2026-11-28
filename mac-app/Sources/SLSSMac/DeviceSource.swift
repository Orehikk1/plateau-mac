import Foundation

/// Everything the controller needs from "a device".
///
/// Two implementations: the real serial link, and a replay of captured
/// traffic. The app cannot tell them apart, which means every screen and
/// every control can be exercised and verified with no hardware attached —
/// and the same code path is what runs against the real battery.
protocol DeviceSource: AnyObject {
    /// Human-readable identity of the connection, or nil if unavailable.
    func connect() -> String?
    func close()
    /// Sends a command, returns the reply line.
    func exchange(_ command: String, timeout: TimeInterval) -> String?
    func pollCycle(includeR2: Bool) -> SerialEngine.Frame
    /// Feeds the SS01 watchdog. Sent on its own timer, never conditionally.
    func keepalive()
    /// True when this is not real hardware, so the UI can say so plainly.
    var isSimulated: Bool { get }
}

extension SerialEngine: DeviceSource {
    var isSimulated: Bool { false }
}

/// Replays real captured device traffic.
///
/// Frames come from `protocol-notes/com3_transcript_full.txt` — genuine
/// recorded replies from the hardware, not invented values. Writes are
/// modelled on the real device's observed behaviour: `M0`/`M1` reply with
/// the adopted mode and change what subsequent `R1` reads report, which is
/// exactly what the capture shows.
final class ReplayDevice: DeviceSource, @unchecked Sendable {

    private var r1Lines: [String] = []
    private var r2Lines: [String] = []
    private var sssLines: [String] = []
    private var index = 0
    private var loaded = false

    /// Mode the simulated device currently reports, mutated by M0/M1 so the
    /// control loop can be verified end to end.
    private var chargeMode = 0

    var isSimulated: Bool { true }

    /// Loading is deferred to first use, on the serial queue, and never runs
    /// from `init`.
    ///
    /// It used to read the transcript in the initialiser. That initialiser is
    /// reached from a `@StateObject` default value, which SwiftUI evaluates on
    /// the main thread while it is building the window — so a slow or blocking
    /// `open()` blocks window construction itself. On a signed app bundle the
    /// first read of a file under `~/Desktop` goes through a privacy consent
    /// check, and that check cannot resolve while the app has no window to
    /// show a prompt over. The app launched, ran, and never drew anything.
    ///
    /// The general rule this is an instance of: nothing that touches the file
    /// system belongs on the main thread, and nothing at all belongs in the
    /// initialiser of an object SwiftUI constructs during layout.
    private func ensureLoaded() {
        guard !loaded else { return }
        loaded = true
        load()
    }

    private func load() {
        // The transcript ships inside the app, alongside the battery photo and
        // the reference curves.
        //
        // It used to be read from the project folder on the Desktop. A signed
        // app bundle has no standing right to read the user's Desktop, so that
        // silently returned nothing and the app reported "No device" with no
        // hint why. Replay data is application data; it belongs in the bundle.
        guard let text = bundledTranscript() ?? projectTranscript() else { return }

        // Note: the transcript uses CRLF, and Swift treats "\r\n" as ONE
        // grapheme cluster — so split(separator: "\n") finds nothing and
        // returns the whole file as a single line. Use .newlines instead.
        for line in text.components(separatedBy: .newlines) {
            guard let start = line.range(of: "RX: '") else { continue }
            let body = line[start.upperBound...].replacingOccurrences(of: "\\r'", with: "")
            if body.contains("=R1") { r1Lines.append(body) }
            else if body.contains("=R2") { r2Lines.append(body) }
            else if body.contains("=SSS") { sssLines.append(body) }
        }
    }

    private func bundledTranscript() -> String? {
        AppResources.text("com3_transcript_full", "txt")
    }

    /// Development fallback, for running out of the source tree where the
    /// working directory is the project rather than `/`.
    private func projectTranscript() -> String? {
        let candidates = [
            "protocol-notes/com3_transcript_full.txt",
            "../protocol-notes/com3_transcript_full.txt",
            "../../protocol-notes/com3_transcript_full.txt",
        ]
        guard let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else { return nil }
        return try? String(contentsOfFile: path, encoding: .utf8)
    }

    func connect() -> String? {
        ensureLoaded()
        return r1Lines.isEmpty ? nil : "replay · captured session"
    }

    func close() {}

    /// Replay has no watchdog to feed, but the call has to exist so the real
    /// path and the replay path stay the same shape.
    func keepalive() {}

    func exchange(_ command: String, timeout: TimeInterval) -> String? {
        ensureLoaded()
        switch command {
        case "M0": chargeMode = 0; return "0;"
        case "M1": chargeMode = 1; return "1;"
        case "SSA33": startDischarge(); return nil
        case "SSA32": testActive = false; return nil
        case "R1": return nextR1()
        case "R2": return nextR2()
        case "SSS": return nextSSS()
        default: return nil
        }
    }

    // MARK: Simulated discharge
    //
    // Pressing START in replay mode has to do something, or four of the five
    // screens can never be looked at without the bench plugged in. So replay
    // honours the load commands and plays a discharge back.
    //
    // The voltages are not invented. They are read from `Referenzakku1.TXT`,
    // the vendor's own recorded curve for a 2008 pack, sampled once a second —
    // real measurements from real hardware, just not from the pack in front of
    // you. The header says REPLAY the whole time it is running.

    private var testActive = false
    private var dischargeStart: Date?
    private var referenceCurve: [Double] = []
    /// Replay runs the curve faster than real time so a two-and-a-half hour
    /// test can be watched end to end. One second of wall clock is one minute
    /// of the recorded run.
    /// Dev flag `-replaySpeed 1` plays it in real time (CPU checks).
    private let replaySpeed: Double = {
        let v = UserDefaults.standard.double(forKey: "replaySpeed"); return v > 0 ? v : 60
    }()

    /// Dev flag `-replayCSV <path>`: play a saved test (Library CSV: elapsed,
    /// pack volts, 23 cells) instead of the vendor curve, so the cells really
    /// drift apart as they did on that pack (demo of the live cell chart).
    private lazy var csvRun: [(t: Double, v: Double, cells: [Double])] = {
        guard let path = UserDefaults.standard.string(forKey: "replayCSV"),
              let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        var out: [(t: Double, v: Double, cells: [Double])] = []
        for line in text.components(separatedBy: .newlines).dropFirst() {
            let f = line.split(separator: ",").map(String.init)
            guard f.count >= 27, let t = Double(f[1]), let v = Double(f[2]) else { continue }
            let cells = f[4..<27].compactMap(Double.init)
            if cells.count == 23 { out.append((t, v, cells)) }
        }
        return out
    }()
    private var csvIndex = 0

    /// The saved test's row for the replayed moment, or nil when not used.
    private func csvRow() -> (t: Double, v: Double, cells: [Double])? {
        guard testActive, let start = dischargeStart, !csvRun.isEmpty else { return nil }
        let t = Date().timeIntervalSince(start) * replaySpeed
        while csvIndex + 1 < csvRun.count, csvRun[csvIndex + 1].t <= t { csvIndex += 1 }
        // Past the end of the saved test: hold its last reading, as a real
        // pack would sit at its end voltage until the cutoff stops the load.
        return csvRun[csvIndex]
    }

    private func startDischarge() {
        csvIndex = 0
        if referenceCurve.isEmpty { referenceCurve = ReferenceCurves.load("Referenzakku1") }
        dischargeStart = Date()
        testActive = true
    }

    /// Pack voltage the simulated run is at, or nil when it is not running or
    /// has played to the end.
    private func replayPackVoltage() -> Double? {
        if !csvRun.isEmpty { return csvRow()?.v }
        guard testActive, let start = dischargeStart, !referenceCurve.isEmpty else { return nil }
        let elapsed = Date().timeIntervalSince(start) * replaySpeed
        let i = Int(elapsed)
        guard i < referenceCurve.count else {
            testActive = false
            return nil
        }
        return referenceCurve[i]
    }

    /// SSS during a replayed test: word 1 = pack volts x 10 from the curve,
    /// word 4 = 78 (the load's own "running" value), heatsink words near the
    /// 66 °C a real 2 A run settles at, and the checksum made to match. At
    /// rest, the recorded frames as they are.
    private func nextSSS() -> String? {
        guard let v = replayPackVoltage() else { return sssLines.isEmpty ? nil : sssLines[index % sssLines.count] }
        let w1 = Int((v * 10).rounded()), w2 = 611, w3 = 613, w4 = 78
        let words = [8279, w1, w2, w3, w4, (w1 + w2 + w3 + w4) % 255]
        return words.flatMap { [String($0 / 256), String($0 % 256)] }.joined(separator: ";") + ";=SSS"
    }

    /// Returns a recorded R1 frame with field0 overridden to the mode the
    /// simulated device is currently in, and field1 to whether the simulated
    /// load is running — so pressing a button visibly changes what the device
    /// reports back, exactly as real hardware does.
    private func nextR1() -> String? {
        guard !r1Lines.isEmpty else { return nil }
        var fields = r1Lines[index % r1Lines.count].components(separatedBy: ";")
        guard fields.count > 1 else { return nil }
        fields[0] = String(chargeMode)
        // R1[1] is "charger engaged" (audit 2026-10-18), not "load running":
        // the replay never charges, so it is always 0.
        fields[1] = "0"
        return fields.joined(separator: ";")
    }

    /// A recorded R2 frame, with the 23 cell values rewritten to the pack
    /// voltage the replayed curve has reached.
    ///
    /// The recorded frame's own cell-to-cell differences are preserved, so the
    /// pack still looks like a real pack rather than 23 identical cells — only
    /// the level moves.
    private func nextR2() -> String? {
        guard !r2Lines.isEmpty else { return nil }
        var fields = r2Lines[index % r2Lines.count].components(separatedBy: ";")
        if fields.count >= 65, let row = csvRow() {
            // cell V = 2.0 + raw / 128
            for (n, i) in (15..<38).enumerated() { fields[i] = String(Int(((row.cells[n] - 2.0) * 128).rounded())) }
            return fields.joined(separator: ";")
        }
        guard fields.count >= 65, let target = replayPackVoltage() else {
            return fields.joined(separator: ";")
        }
        let raws = (15..<38).compactMap { Int(fields[$0]) }
        let rawSum = Double(raws.reduce(0, +))
        guard rawSum > 0, target > 46 else { return fields.joined(separator: ";") }
        // Pack volts = 23 x 2.0 + sum(raw) / 128.
        let scale = (target - 46) * 128 / rawSum
        for (n, i) in (15..<38).enumerated() where n < raws.count {
            fields[i] = String(Int((Double(raws[n]) * scale).rounded()))
        }
        return fields.joined(separator: ";")
    }

    func pollCycle(includeR2: Bool) -> SerialEngine.Frame {
        var frame = SerialEngine.Frame()
        frame.r1 = SLSSProtocol.parseR1(exchange("R1", timeout: 1))
        frame.sss = SLSSProtocol.parseSSS(exchange("SSS", timeout: 1))
        if includeR2 { frame.r2 = SLSSProtocol.parseR2(exchange("R2", timeout: 1)) }
        index += 1
        return frame
    }
}
