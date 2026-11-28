import Foundation

/// A finished test, as it is written to disk and read back years later.
///
/// The point of this type is the last part of that sentence. A pack tested
/// today gets tested again in two or three years, and the question then is not
/// "what is its capacity" but "how much has it lost". That comparison only
/// works if today's record still means the same thing when it is read back, so
/// everything needed to interpret the numbers is stored beside them: the
/// current the capacity was integrated from, the reference the percentage was
/// taken against, the cutoff that ended the run, and which version of this app
/// wrote it. A file that only stored "5.12 Ah" would be worth much less.
struct StoredTest: Codable, Identifiable, Equatable {

    var id: String { fileStem }

    // Identity
    var serial: String
    var revision: String
    var customer: String
    var tester: String
    /// Year of manufacture, derived from the serial by the same rule the
    /// original uses.
    var packYear: Int?

    // When
    var startedAt: Date
    var endedAt: Date
    var durationSeconds: Double

    // Result
    var ahToStatusRed: Double
    var ahTotal: Double
    var wattHours: Double
    var capacityPercent: Double
    var rangeI2Km: Int
    var rangeX2Km: Int

    // Pack condition at the end
    var finalPackVoltage: Double?
    var cellSpreadVolts: Double?
    var minCellVolts: Double?
    var maxCellVolts: Double?
    var maxPackTempCelsius: Double?
    var wentStatusRed: Bool

    // How the numbers were arrived at, so they can still be read in 2030
    var dischargeCurrentAmps: Double
    var referenceCapacityAh: Double
    var cutoffVolts: Double
    var recordGateVolts: Double
    var wasReplay: Bool
    var appVersion: String

    /// Minute rows, enough to redraw every diagram without the raw samples.
    var minutes: [StoredMinute]

    /// BMS fault fields seen non-zero ("field 4 = 128"); nil = none or not recorded.
    var bmsFaults: [String]? = nil
    /// Temperature sensors (1-4) the BMS flagged not valid during the test.
    var tempSensorsNotValid: [Int]? = nil
    /// True when the BMS already reported a fault at the first read of the test.
    var redAtStart: Bool? = nil
    /// Ah when the pack first fell to a real 68 V: the Balance 68 figure of a
    /// run that went deeper. Nil on older records.
    var ahToBalance68: Double? = nil
    /// 2 = volts on the corrected scale (2026-10-20). Missing = converted by
    /// scripts/migrate_volt_scale.py or never needed it.
    var voltScale: Int? = 2

    /// Free text the operator adds afterwards.
    var notes: String = ""

    /// Year the cells were replaced (fully or partly), when the pack was
    /// refurbished. The label year is the case, not the cells: refurbished
    /// packs keep their old label (owner, 2026-10-19). Nil = original cells
    /// or not known.
    var cellsReplacedYear: Int? = nil
    /// "full" or "partial" when known.
    var cellsReplacedKind: String? = nil

    struct StoredMinute: Codable, Equatable {
        var minute: Int
        var ah: Double
        var statusOK: Bool
        var keyLevel: Int?
        /// Cell percentages on the vendor's 0–130 scale.
        var cellPercents: [Double]
        var tempsCelsius: [Double]
    }

    /// Stable, sortable, human-readable file name.
    var fileStem: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HHmm"
        let stamp = f.string(from: startedAt)
        let name = serial.isEmpty ? "unknown" : serial
        return "\(stamp)_\(BatteryLibrary.safe(name))"
    }

    var dateText: String {
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy HH:mm"
        return f.string(from: startedAt)
    }

    var durationText: String {
        // A record imported from a printed protocol has no elapsed time unless
        // the sheet happened to show one. Rendering that as 00:00:00 reads as
        // a test that took no time — a wrong value where a dash is the honest
        // one.
        guard durationSeconds > 0 else { return unknownValue }
        let t = Int(durationSeconds)
        return String(format: "%02d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
    }

    /// True when this row came from someone else's software rather than a run
    /// this app measured.
    ///
    /// `appVersion` is the field that records what produced a number, so it is
    /// also what distinguishes an imported result from a measured one. The
    /// Library shows the difference rather than leaving it to whoever opens
    /// the JSON.
    var isImported: Bool { appVersion.contains("imported from") }
    /// Ran to the original's "68" (a real 68 V).
    var isBalance68: Bool { isImported || abs(cutoffVolts - 68) < 1 }
}

/// The folder of finished tests, and everything that reads or writes it.
///
/// Tests are files, one per test, in a folder the operator can see, copy to a
/// backup drive and open without this app. There is no database and no index:
/// the folder *is* the index, so nothing can get out of step with it and a
/// half-written index can never lose a test that is sitting right there.
@MainActor
final class BatteryLibrary: ObservableObject {

    static let shared = BatteryLibrary()

    @Published private(set) var tests: [StoredTest] = []
    @Published private(set) var lastError: String?
    /// Set briefly after a save, so the UI can confirm it happened.
    @Published private(set) var lastSaved: StoredTest?

    /// `~/Documents/SL-SS Mac/Library`.
    ///
    /// Documents rather than Application Support: this is the operator's own
    /// record of their own packs, it needs to be findable in Finder, and it
    /// needs to be picked up by whatever backs the machine up.
    nonisolated static var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("SL-SS Mac/Library", isDirectory: true)
    }

    private init() { reload() }

    // MARK: Reading

    func reload() {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let urls = try fm.contentsOfDirectory(at: Self.folder,
                                                  includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var loaded: [StoredTest] = []
            for url in urls {
                guard let data = try? Data(contentsOf: url),
                      let test = try? decoder.decode(StoredTest.self, from: data) else { continue }
                loaded.append(test)
            }
            tests = loaded.sorted { $0.startedAt > $1.startedAt }
            lastError = nil
        } catch {
            lastError = "Could not read the library: \(error.localizedDescription)"
        }
    }

    /// Every test of one pack, oldest first — the history that makes a
    /// re-test meaningful.
    func history(forSerial serial: String) -> [StoredTest] {
        let key = Self.normalise(serial)
        guard !key.isEmpty else { return [] }
        return tests
            .filter { Self.normalise($0.serial) == key }
            .sorted { $0.startedAt < $1.startedAt }
    }

    /// The label a test with no serial number is grouped under.
    ///
    /// These used to be dropped from the grouping entirely, which meant a test
    /// saved before anyone typed the serial existed as a file but appeared
    /// nowhere in the app. A measurement that took two and a half hours must
    /// not be able to go invisible because of a blank text field, so they are
    /// grouped here instead, and the serial can be filled in afterwards.
    nonisolated static let noSerialLabel = "— no serial —"

    /// Distinct packs in the library, most recently tested first.
    /// Serials already on disk that begin with what has been typed.
    ///
    /// Case- and space-insensitive, because a serial gets typed off a worn
    /// label under bench light and the shape of it matters more than the case.
    /// The placeholder used for tests saved before anyone entered a serial is
    /// never suggested — it is a bucket, not a pack.
    func serialsMatching(_ prefix: String) -> [String] {
        let key = Self.normalise(prefix)
        guard !key.isEmpty else { return [] }
        var seen = Set<String>()
        return tests.compactMap { test -> String? in
            let s = test.serial.trimmingCharacters(in: .whitespaces)
            guard !s.isEmpty, s != Self.noSerialLabel else { return nil }
            guard Self.normalise(s).hasPrefix(key) else { return nil }
            guard seen.insert(Self.normalise(s)).inserted else { return nil }
            return s
        }
        .sorted()
    }

    var packs: [(serial: String, tests: [StoredTest])] {
        var byPack: [String: [StoredTest]] = [:]
        for t in tests {
            let key = Self.normalise(t.serial)
            byPack[key.isEmpty ? Self.noSerialLabel : key, default: []].append(t)
        }
        return byPack
            .map { key, group in
                (serial: key == Self.noSerialLabel
                    ? Self.noSerialLabel
                    : (group.first { !$0.serial.isEmpty }?.serial ?? key),
                 tests: group.sorted { $0.startedAt < $1.startedAt })
            }
            .sorted { ($0.tests.last?.startedAt ?? .distantPast) > ($1.tests.last?.startedAt ?? .distantPast) }
    }

    /// Fills in or corrects the serial on several tests at once.
    ///
    /// A run archived before anyone typed the serial is the common case, and
    /// it is rarely just one — a morning of testing produces a row of them.
    /// Assigning them one at a time is the kind of chore that ends with the
    /// serial never being filled in at all.
    func setSerial(_ serial: String, onAll tests: [StoredTest]) {
        for test in tests { setSerial(serial, on: test, reloadAfter: false) }
        reload()
    }

    /// Fills in or corrects the serial on a stored test, and renames its files
    /// so the folder stays readable without this app.
    func setSerial(_ serial: String, on test: StoredTest, reloadAfter: Bool = true) {
        let fm = FileManager.default
        var updated = test
        updated.serial = serial.trimmingCharacters(in: .whitespaces)
        // The year of manufacture is derived from the serial, so filling the
        // serial in afterwards has to fill the year in too. Without this a
        // test named after the fact kept a blank year for ever, and the year
        // is half the point of matching a pack to its own history.
        updated.packYear = BatteryInfo(serial: updated.serial).derivedDate?.year
        guard let old = try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)
            .filter({ $0.deletingPathExtension().lastPathComponent.hasPrefix(test.fileStem) }),
              !old.isEmpty else { return }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        for url in old {
            let ext = url.pathExtension
            let target = uniqueTarget(stem: updated.fileStem, ext: ext, replacing: url)
            if ext == "json" {
                try? encoder.encode(updated).write(to: target, options: .atomic)
                if target != url { try? fm.removeItem(at: url) }
            } else if target != url {
                try? fm.moveItem(at: url, to: target)
            }
        }
        if reloadAfter { reload() }
    }

    /// Where a renamed file should land.
    ///
    /// Two tests of the same pack started in the same minute would otherwise
    /// rename onto each other and one would be lost. The stem carries the
    /// start time to the minute, so that is rare — and silently destroying a
    /// two-and-a-half hour measurement is not something to leave to rarity.
    private func uniqueTarget(stem: String, ext: String, replacing existing: URL) -> URL {
        var candidate = Self.folder.appendingPathComponent("\(stem).\(ext)")
        var n = 2
        while candidate != existing, FileManager.default.fileExists(atPath: candidate.path) {
            candidate = Self.folder.appendingPathComponent("\(stem)-\(n).\(ext)")
            n += 1
        }
        return candidate
    }

    // MARK: Writing

    @discardableResult
    func save(_ test: StoredTest, samplesCSV: String?) -> URL? {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601

            let url = uniqueURL(for: test.fileStem, ext: "json")
            try encoder.encode(test).write(to: url, options: .atomic)

            if let samplesCSV {
                let csvURL = url.deletingPathExtension().appendingPathExtension("csv")
                try samplesCSV.write(to: csvURL, atomically: true, encoding: .utf8)
            }

            lastError = nil
            lastSaved = test
            reload()
            return url
        } catch {
            lastError = "Could not save the test: \(error.localizedDescription)"
            return nil
        }
    }

    /// Rewrites a record in place — used when notes are edited.
    func update(_ test: StoredTest) {
        let fm = FileManager.default
        guard let url = try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)
            .first(where: { $0.lastPathComponent.hasPrefix(test.fileStem) && $0.pathExtension == "json" })
        else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(test).write(to: url, options: .atomic)
        reload()
    }

    private func uniqueURL(for stem: String, ext: String) -> URL {
        var candidate = Self.folder.appendingPathComponent("\(stem).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = Self.folder.appendingPathComponent("\(stem)-\(n).\(ext)")
            n += 1
        }
        return candidate
    }

    // MARK: Helpers

    /// Serial numbers get typed by hand and read off a worn label, so packs
    /// are matched on a normalised form rather than character for character.
    nonisolated static func normalise(_ s: String) -> String {
        s.uppercased().filter { $0.isLetter || $0.isNumber }
    }

    nonisolated static func safe(_ s: String) -> String {
        let allowed = s.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return allowed.isEmpty ? "unknown" : String(allowed.prefix(40))
    }

    nonisolated static let appVersion: String = {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        return "Plateau \(v)"
    }()
}
