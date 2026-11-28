import SwiftUI
import Combine

/// Replaying a finished test as a timelapse.
///
/// A discharge takes two and a half to four hours. Nobody watches one. But a
/// month later, looking at a pack that failed, the question is not what the
/// final number was — that is in the Library already — it is *how* it got
/// there: whether the pack sagged evenly or one cell let go, whether the knee
/// came early, whether a cell that looked fine at the start was the first to
/// collapse. That is a shape over time, and the only honest way to see a shape
/// is to watch it.
///
/// So: play the recorded run back at up to 300×, with a scrubber. Three hours
/// becomes thirty-six seconds.
///
/// **It reads the CSV, not the JSON.** The JSON record keeps one row per
/// minute, which is enough for the table and too coarse for a curve. The CSV
/// beside it holds every sample the app took — one per `R2` read — with pack
/// voltage, all twenty-three cells and the four raw temperatures. Replaying
/// that gives back the real curve rather than a staircase of minute averages.
///
/// Nothing here touches `TestSession`. A playback is a finished run being
/// looked at; a session is a live run being measured, and the two must not be
/// able to contaminate each other.
@MainActor
final class Playback: ObservableObject {

    struct Sample {
        let elapsed: TimeInterval
        let packVoltage: Double?
        let ah: Double
        let cellsVolts: [Double]
        let tempsRaw: [Int]
    }

    /// Speeds offered on the transport. 1× is there for completeness; 60×
    /// turns an hour into a minute, and 300× is the one that actually gets
    /// used — a full discharge in about half a minute.
    static let speeds: [Double] = [1, 10, 60, 300]

    @Published private(set) var samples: [Sample] = []
    @Published private(set) var index = 0
    @Published private(set) var playing = false
    @Published var speed: Double = 60
    @Published private(set) var loadError: String?

    let test: StoredTest
    private var timer: AnyCancellable?

    init(test: StoredTest) {
        self.test = test
    }

    var current: Sample? { samples.indices.contains(index) ? samples[index] : nil }
    var duration: TimeInterval { samples.last?.elapsed ?? 0 }
    var isAtEnd: Bool { index >= samples.count - 1 }

    var elapsedText: String {
        let t = Int(current?.elapsed ?? 0)
        return String(format: "%02d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
    }

    // MARK: Loading

    /// Reads the run's CSV off disk.
    ///
    /// Off the main thread, and the result is handed back on it. The file can
    /// be several thousand rows; parsing it inside a view body is exactly the
    /// mistake `archive/APP.md` records twice.
    func load() {
        let stem = test.fileStem
        Task.detached(priority: .userInitiated) {
            let (rows, problem) = Self.parse(stem: stem)
            await MainActor.run {
                if let problem {
                    self.loadError = problem
                } else {
                    self.samples = rows
                    self.index = 0
                    // Dev: -timelapseAt 0.95 jumps to that point of the run.
                    if let f = Double(UserDefaults.standard.string(forKey: "timelapseAt") ?? "") { self.seek(toFraction: f) }
                    self.loadError = rows.isEmpty ? "The CSV for this test has no sample rows." : nil
                }
            }
        }
    }

    private nonisolated static func parse(stem: String) -> (rows: [Sample], problem: String?) {
        let fm = FileManager.default
        let folder = BatteryLibrary.folder
        // `save` uniquifies names when two runs land on the same stem, so the
        // file may be `stem.csv` or `stem-2.csv`. Match on the prefix.
        guard let all = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            return ([], "Cannot read the Library folder.")
        }
        let candidates = all.filter {
            $0.pathExtension == "csv" && $0.deletingPathExtension().lastPathComponent.hasPrefix(stem)
        }
        guard let url = candidates.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).first else {
            return ([], "No CSV beside this test. Runs recorded before samples were exported cannot be replayed.")
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ([], "Could not read \(url.lastPathComponent).")
        }

        var rows: [Sample] = []
        var isHeader = true
        for line in text.components(separatedBy: .newlines) {
            if isHeader { isHeader = false; continue }
            let f = line.components(separatedBy: ",")
            // timestamp, elapsed_s, pack_voltage_V, ah, cell1…cell23, t1…t4
            guard f.count >= 4, let elapsed = Double(f[1]), let ah = Double(f[3]) else { continue }
            let cells = (4..<min(27, f.count)).compactMap { Double(f[$0]) }
            let temps = (27..<min(31, f.count)).compactMap { Int(f[$0]) }
            rows.append(Sample(elapsed: elapsed,
                               packVoltage: Double(f[2]),
                               ah: ah,
                               cellsVolts: cells,
                               tempsRaw: temps))
        }
        return (rows, nil)
    }

    // MARK: Transport

    func play() {
        guard !samples.isEmpty else { return }
        if isAtEnd { index = 0 }
        virtualTime = current?.elapsed ?? 0
        playing = true
        schedule()
    }

    func pause() {
        playing = false
        timer?.cancel()
        timer = nil
    }

    func toggle() { playing ? pause() : play() }

    func seek(toFraction f: Double) {
        guard !samples.isEmpty else { return }
        index = max(0, min(samples.count - 1, Int(f * Double(samples.count - 1))))
        virtualTime = current?.elapsed ?? 0
    }

    /// Jumps to the first sample at or after this Ah (dragging on the cell chart).
    func seek(toAh ah: Double) {
        guard !samples.isEmpty else { return }
        index = samples.firstIndex(where: { $0.ah >= ah }) ?? samples.count - 1
        virtualTime = current?.elapsed ?? 0
    }

    func step(_ delta: Int) {
        guard !samples.isEmpty else { return }
        pause()
        index = max(0, min(samples.count - 1, index + delta))
        virtualTime = current?.elapsed ?? 0
    }

    /// Where the playback head is in the *run's* own time, in seconds.
    ///
    /// This has to be its own clock. The obvious implementation — take the
    /// current sample's timestamp, add one tick's worth of scaled time, walk
    /// forward to the first sample past it — looks right and is not: it
    /// advances by at least one sample every tick no matter what the speed is.
    /// Samples sit about twenty seconds apart, the timer runs at 20 Hz, so
    /// every speed below roughly 400 × played at exactly the same rate and the
    /// speed buttons did nothing. Keeping a clock that is independent of the
    /// sample spacing is what makes 1 × mean 1 ×.
    private var virtualTime: TimeInterval = 0

    /// Advances the run's clock by wall-clock time scaled by `speed`.
    ///
    /// The tick is fixed at 20 Hz and the clock moves by `tick × speed`, so a
    /// 300 × playback asks for the same twenty redraws a second as a 1 × one
    /// and simply skips further through the samples between them.
    private func schedule() {
        timer?.cancel()
        let tick = 1.0 / 20.0
        timer = Timer.publish(every: tick, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self, self.playing, !self.samples.isEmpty else { return }
                self.virtualTime += tick * self.speed
                var i = self.index
                while i < self.samples.count - 1,
                      self.samples[i + 1].elapsed <= self.virtualTime { i += 1 }
                self.index = i
                if self.isAtEnd { self.pause() }
            }
    }
}
