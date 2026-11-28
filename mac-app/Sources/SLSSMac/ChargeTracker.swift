import Foundation
import SwiftUI

/// One finished (or stopped) charge, saved beside the Library so a pack's
/// history shows charges as well as tests (IDEAS M3).
struct ChargeRecord: Codable, Identifiable, Equatable {
    var id: String { "\(Int(startedAt.timeIntervalSince1970))_\(serial)" }
    var serial: String
    var startedAt: Date
    var endedAt: Date
    var mode: String                 // "2A" / "0.6A"
    var startVolts: Double?
    var endVolts: Double?
    var ahInEstimate: Double         // charge-mode current x time; the charger tapers at the end
    var startPercent: Int?           // BMS charge level
    var endPercent: Int?
    var endedFull: Bool

    var durationText: String {
        let t = Int(endedAt.timeIntervalSince(startedAt))
        return String(format: "%d h %02d min", t / 3600, (t % 3600) / 60)
    }
    var dateText: String { let f = DateFormatter(); f.dateFormat = "dd.MM.yyyy HH:mm"; return f.string(from: startedAt) }
}

/// Follows a charge while it runs: progress, time to full, Ah in, and saves
/// the record when it ends (IDEAS M1-M3).
@MainActor
final class ChargeTracker: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var startedAt: Date?
    @Published private(set) var startVolts: Double?
    @Published private(set) var mode = "2A"
    @Published private(set) var ahIn = 0.0
    @Published private(set) var startPercent: Int?
    @Published private(set) var percent: Int?
    @Published private(set) var full = false
    /// Set when a charge ends; the Bench shows it until dismissed.
    @Published var justFinished: ChargeRecord?

    private var lastTick: Date?
    private var history: [(Date, Double)] = []
    private var serial = ""

    var current: Double { mode == "2A" ? 2.0 : 0.6 }

    func update(r1: SLSSProtocol.R1Reading?, r2: SLSSProtocol.R2Reading?, packVolts: Double?, serial: String) {
        guard let r1 else { return }
        let now = Date()
        if let b = r2?.bmsCharge {
            let p = Int((Double(b) / 255 * 100).rounded())
            percent = p
            if active { history.append((now, Double(p))); history.removeAll { now.timeIntervalSince($0.0) > 1200 } }
        }
        if r1.chargerEngaged {
            if !active {
                active = true; full = false; startedAt = now; startVolts = packVolts
                mode = r1.chargeMode; ahIn = 0; startPercent = percent; history = []; lastTick = now
                self.serial = serial
            } else if let t = lastTick {
                ahIn += current * now.timeIntervalSince(t) / 3600
                lastTick = now
                mode = r1.chargeMode
                if !serial.isEmpty { self.serial = serial }
            }
            if (r1.endOfChargeRamp ?? 0) >= 3000, !full {
                full = true
                finish(full: true, endVolts: packVolts)
            }
        } else if active {
            if let s = startedAt, now.timeIntervalSince(s) > 60, !full { finish(full: false, endVolts: packVolts) }
            active = false; full = false
        }
    }

    /// Time to full. From the BMS level's rise over the last 20 minutes when it
    /// moves; otherwise from the remaining share of 5.2 Ah at the charge
    /// current, plus 15 minutes of topping off (2 A after a deep discharge
    /// took 2 h 13-15 min on 2026-10-18).
    var timeToFull: TimeInterval? {
        guard active, !full, let p = percent else { return nil }
        if let first = history.first, let last = history.last, last.0.timeIntervalSince(first.0) > 300, last.1 > first.1 {
            let rate = (last.1 - first.1) / last.0.timeIntervalSince(first.0)
            return max(0, (100 - last.1) / rate)
        }
        return Double(100 - p) / 100 * 5.2 / current * 3600 + 900
    }

    private func finish(full: Bool, endVolts: Double?) {
        guard let s = startedAt else { return }
        let rec = ChargeRecord(serial: serial, startedAt: s, endedAt: Date(), mode: mode, startVolts: startVolts,
                               endVolts: endVolts, ahInEstimate: ahIn, startPercent: startPercent, endPercent: percent,
                               endedFull: full)
        Self.save(rec)
        justFinished = rec
    }

    // MARK: Storage

    nonisolated static var folder: URL {
        BatteryLibrary.folder.deletingLastPathComponent().appendingPathComponent("Charges", isDirectory: true)
    }

    static func save(_ r: ChargeRecord) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(r) {
            try? data.write(to: folder.appendingPathComponent("\(r.id).json"))
        }
    }

    static func load(serial: String) -> [ChargeRecord] {
        let key = BatteryLibrary.normalise(serial)
        guard !key.isEmpty, let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return urls.compactMap { try? dec.decode(ChargeRecord.self, from: Data(contentsOf: $0)) }
            .filter { BatteryLibrary.normalise($0.serial) == key }
            .sorted { $0.startedAt > $1.startedAt }
    }
}
