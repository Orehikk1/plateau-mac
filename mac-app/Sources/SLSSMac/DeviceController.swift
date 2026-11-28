import Foundation
import Combine

/// Owns the serial link and is the only thing allowed to touch it.
///
/// Design notes:
///
/// * **One queue, no interleaving.** The poll loop and any user-initiated
///   write both run on `queue`. A button press can therefore never land in
///   the middle of a poll's request/response pair, which on a line-oriented
///   protocol like this would desynchronise the stream.
///
/// * **Keepalive is unconditional.** The SS01 stops discharging if it hears
///   nothing for 15 seconds (official manual). `SSW89` goes out every cycle
///   exactly as the Windows app does it. This is not optional and is not
///   tied to any UI state.
///
/// * **The keepalive runs on its own schedule.** It used to be a step inside
///   the poll cycle, which meant its spacing grew with every timeout: three
///   reads at up to two seconds each, plus a user command, plus the one
///   second between cycles, and the gap between two `SSW89` sends could
///   approach the fifteen seconds after which the SS01 stops the load. It now
///   goes out on a timer of its own, on the same queue so it still cannot
///   land mid-frame.
@MainActor
final class DeviceController: ObservableObject {

    // MARK: Published state

    enum Link: Equatable {
        case searching
        case connected(port: String)
        case failed(String)

        var isConnected: Bool { if case .connected = self { return true }; return false }
    }

    @Published private(set) var link: Link = .searching
    @Published private(set) var r1: SLSSProtocol.R1Reading?
    @Published private(set) var r2: SLSSProtocol.R2Reading?
    @Published private(set) var sss: SLSSProtocol.SSSReading?
    @Published private(set) var lastUpdate: Date?
    /// Poll cycle the current `r1` came from, and the cycle the current `r2`
    /// came from.
    ///
    /// R2 is read roughly every twenty cycles, so a reader that decides
    /// something from cells right after a command has to know whether the
    /// cells it holds are from that command's cycle or from before it.
    /// Timestamps are not good enough here: R1 and R2 from the same cycle are
    /// published together, and comparing their dates against a date taken
    /// slightly later in the same run-loop turn rejects a frame that is
    /// perfectly current. Cycle numbers make the comparison exact.
    @Published private(set) var r1Cycle: Int = 0
    @Published private(set) var r2Cycle: Int = 0
    /// Poll cycle the current `sss` came from. A failed SSS read leaves the
    /// last good frame in place, so its voltage is only trusted while fresh.
    @Published private(set) var sssCycle: Int = 0

    /// The Kanal selection: which cell the "Zelle" readout shows. 0 shows
    /// none, as the original's own `Kanal 0` does; 1-23 are the cells.
    @Published private(set) var channel: Int = 0

    /// The voltage of the cell `channel` selects, from the latest R2.
    var channelCellVoltage: Double? {
        guard channel > 0, let cells = r2?.cellsVolts, channel <= cells.count else { return nil }
        return cells[channel - 1]
    }

    /// Set while a user-initiated command is in flight, so the UI can show
    /// the affected control as busy rather than silently doing nothing.
    @Published private(set) var pendingCommand: String?
    /// Last command error, surfaced in the UI rather than only logged.
    @Published private(set) var lastError: String?
    /// History of manually sent commands and their replies.
    @Published private(set) var consoleLog: [ConsoleEntry] = []

    // MARK: Internals

    /// All serial I/O and its mutable state live here, off the main actor,
    /// touched only from `queue`. The controller itself stays main-actor for
    /// its `@Published` properties.
    /// The active device, owned by the serial queue rather than the main
    /// actor — the poll loop and command sends both run there, and the source
    /// can switch at runtime when hardware appears or disappears.
    private let sources = SourceBox()
    @Published private(set) var isSimulated = false
    private let queue = DispatchQueue(label: "slss.serial", qos: .userInitiated)
    /// Lock-guarded rather than main-actor state: the poll loop reads it once
    /// per tick from the serial queue, and blocking on the main thread to do
    /// that would be both fragile and needlessly stuttery.
    private let runFlag = AtomicFlag()
    private let cycleCount = Counter()
    /// Set after any user-initiated command so the next poll cycle also reads
    /// R2. Without it, a control that changes the pack's state is followed by
    /// up to twenty seconds of stale cell data, and anything that decides
    /// something from cells right after a command decides it on old values.
    private let wantR2 = AtomicFlag()
    /// R2 is expensive (72 fields) and slow-moving; the real app polls it
    /// roughly every 20-40s rather than every cycle.
    ///
    /// Set on the serial queue from each R1 frame: the SL02 is charging, and
    /// the charge is in its end ramp. Both slow or hold back the R2 read; see
    /// `runCycle`.
    private let chargingFlag = AtomicFlag()
    private let endRampFlag = AtomicFlag()
    private let reanimFlag = AtomicFlag()
    private let rampWatch = RampWatch()

    // MARK: Lifecycle

    func start() {
        guard !runFlag.value else { return }
        runFlag.value = true
        queue.async { [weak self] in self?.runCycle() }
        queue.async { [weak self] in self?.runKeepalive() }
    }

    func stop() {
        runFlag.value = false
        let sources = self.sources
        queue.async { sources.current.close() }
    }

    /// Feeds the SS01 watchdog on its own schedule.
    ///
    /// The load stops if it hears nothing for fifteen seconds. Carrying that
    /// inside the poll cycle tied its spacing to how long the reads took, and
    /// on a degraded link that spacing grows. Five seconds gives three feeds
    /// per watchdog window even if two of them are lost.
    private nonisolated func runKeepalive() {
        guard runFlag.value else { return }
        sources.current.keepalive()
        queue.asyncAfter(deadline: .now() + Self.keepaliveInterval) { [weak self] in
            self?.runKeepalive()
        }
    }

    nonisolated static let keepaliveInterval: TimeInterval = 5
    /// Poll cycles between cell reads. See the note in `runCycle`.
    nonisolated static let r2Interval = 20
    /// Poll cycles between cell reads while the SL02 charges.
    nonisolated static let r2IntervalCharging = 60

    // MARK: Control commands

    /// Cutoff voltage. Defaults to the manufacturer's standard 60 V, which
    /// keeps results comparable between packs, but stays freely adjustable —
    /// real jobs differ, and the operator decides. The last choice is kept
    /// across restarts (22 Oct: a restart after a 68 V test fell back to 60).
    @Published var cutoffVoltage: Double = {
        let v = UserDefaults.standard.double(forKey: "cutoffVoltage")
        return (40...80).contains(v) ? v : 60
    }() {
        didSet { UserDefaults.standard.set(cutoffVoltage, forKey: "cutoffVoltage") }
    }

    /// Runs one of the bench controls.
    ///
    /// A control that cannot be driven never reaches here — the UI renders it
    /// greyed and it does not respond. This guard exists so that stays true
    /// even if a caller forgets.
    ///
    /// Charging on is the one control that is a sequence rather than a single
    /// write. In the original, the button labelled "Laden EIN" emits `STA`,
    /// and `LE` is not on any button at all — it hangs off a delay chain (a
    /// jump to "Wart02" plus a monoflop). Captured traffic shows `SSA32`,
    /// then `STA`, then `LE` about 2.1 s later. The leading `SSA32` is an
    /// interlock: the load stops before the charger engages. Reproduced in
    /// that exact order, because sending `LE` on its own most likely does
    /// nothing, which is the kind of failure that looks like a dead button.
    func run(_ command: Command, argument: String? = nil) {
        guard command.isEnabled else {
            lastError = command.disabledReason ?? "\(command.title) is not available."
            return
        }
        switch command {
        case .channelUp: channel = channel >= 23 ? 0 : channel + 1; return
        case .channelDown: channel = channel <= 0 ? 23 : channel - 1; return
        default: break
        }
        var steps = command.wireSequence
        guard !steps.isEmpty else { return }
        if let argument, steps.count == 1 { steps[0] += argument }
        // Stop everything also ends a reanimation that is running (audit
        // 2026-10-20: MRA was only on its own STOP button).
        if command == .allStop, r1?.reanimationActive == true { steps.append("MRA") }

        pendingCommand = command.title
        lastError = nil
        wantR2.value = true
        // The load's state is the state we commanded — see `isDischarging`.
        // Recorded before the write goes out, so the very next poll cycle
        // already knows a discharge is meant to be running.
        switch command {
        case .dischargeStart: setLoadCommanded(true)
        case .dischargeStop, .allStop:
            Telemetry.shared.recordStop("command", reason: command.title)
            setLoadCommanded(false)
        default: break
        }
        let sources = self.sources
        // The original's delay before the last step of a sequence: STA to LE
        // when charging, LA to SSA33 when starting a discharge.
        let gap: TimeInterval? = command == .chargeOn ? Self.chargeSequenceGap
                               : command == .dischargeStart ? Self.dischargeSequenceGap : nil

        queue.async { [weak self] in
            var results: [(String, String)] = []
            for (i, step) in steps.enumerated() {
                if let gap, steps.count > 1, i == steps.count - 1 {
                    Thread.sleep(forTimeInterval: gap)
                }
                let reply = sources.current.exchange(step, timeout: 1.5)
                results.append((step, reply?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "(no reply)"))
            }
            Task { @MainActor in
                guard let self else { return }
                self.pendingCommand = nil
                for (cmd, reply) in results {
                    self.consoleLog.insert(ConsoleEntry(command: cmd, reply: reply), at: 0)
                    // Also into the telemetry stream, so a hand-probed reply
                    // survives the window closing.
                    Telemetry.shared.recordCommand(cmd, reply: reply, cycle: self.r1Cycle)
                }
                if self.consoleLog.count > 200 {
                    self.consoleLog.removeLast(self.consoleLog.count - 200)
                }
            }
        }
    }

    /// The gap captured between `STA` and `LE` in the original's traffic.
    private static let chargeSequenceGap: TimeInterval = 2.1
    /// The gap captured between `LA` and `SSA33` (2026-10-18).
    private static let dischargeSequenceGap: TimeInterval = 2.0

    /// Sends an arbitrary command and records the reply.
    ///
    /// This is the tool for closing the remaining protocol gaps. `R3` and
    /// `R4` have never been seen answering, and probing them against live
    /// hardware is the single highest-value action left on this project.
    func sendRaw(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pendingCommand = trimmed
        let sources = self.sources
        queue.async { [weak self] in
            let reply = sources.current.exchange(trimmed, timeout: 1.5)
            Task { @MainActor in
                guard let self else { return }
                self.pendingCommand = nil
                let text = reply?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "(no reply)"
                self.consoleLog.insert(ConsoleEntry(command: trimmed, reply: text), at: 0)
                if self.consoleLog.count > 100 { self.consoleLog.removeLast() }
            }
        }
    }

    struct ConsoleEntry: Identifiable {
        let id = UUID()
        let time = Date()
        let command: String
        let reply: String
    }

    // MARK: Poll loop

    /// Runs one poll cycle then reschedules itself.
    ///
    /// Deliberately NOT a `while` loop inside a single `queue.async`. That
    /// occupies the serial queue forever, so a user command enqueued behind
    /// it can never run — every button silently hangs. Scheduling each cycle
    /// as its own work item leaves gaps for commands to interleave, which is
    /// the whole point of putting them on the same queue.
    private nonisolated func runCycle() {
        guard runFlag.value else { return }

        guard let path = sources.connectPreferringHardware() else {
            publish(link: .failed("No battery adapter found"))
            scheduleNext(after: 2.0)
            return
        }
        let simulated = sources.current.isSimulated
        publish(link: .connected(port: path))
        Task { @MainActor in
            if self.isSimulated != simulated { self.isSimulated = simulated }
        }

        // R1 and SSS every cycle; R2 every twenty.
        //
        // The author reads cells once a minute — his diagram says "alle
        // Minuten Zellen lesen" — and matching that exactly was tried. It
        // makes this app worse, because he is not depending on it the way we
        // are. He has a pack voltage once a second from SSS; we derive ours
        // from the cell sum, so our voltage, our discharge curve and our
        // energy integration all move at whatever rate R2 moves at. At one
        // minute the curve becomes a staircase and the Wh figure integrates
        // over minute-old voltages.
        //
        // So: twenty seconds, deliberately unfaithful. SSS word 1 is now
        // decoded and drives the pack voltage on screen, but a discharge
        // still records and integrates from the cell sum, so during a
        // discharge this stays at twenty until the recording moves to SSS
        // too. The waterfall's one row per minute is unaffected either way;
        // that rate is set in TestSession.
        //
        // While the SL02 charges, R2 drops to once a minute. Every R2 read
        // pauses the charge for a moment: R1[3] and R1[7] read 0, the pack
        // dips about 2.5 V, and the R1[11] end-of-charge ramp restarts from
        // 0. On 2026-10-17 two ramps were cut off this way, at 957 and 2092,
        // before the third reached 3000 and ended the charge. While the ramp
        // is running, R2 waits until it is over. The pack voltage on screen
        // comes from SSS word 1 meanwhile, so nothing goes stale.
        let n = cycleCount.next()
        let forced = wantR2.value
        if forced { wantR2.value = false }
        let charging = chargingFlag.value && !loadFlag.value
        // Replay is sped up (one second = up to a minute of test), so it reads
        // the cells every other cycle; a real link keeps its slower rates.
        let interval = sources.current.isSimulated ? 2 : (charging ? Self.r2IntervalCharging : Self.r2Interval)
        let due = n == 1 || n % interval == 0
        // The original reads no R2 during reanimation (2026-10-18 recording),
        // so neither do we while R1[8] says it is running.
        let includeR2 = !reanimFlag.value && (forced || (due && !(charging && endRampFlag.value)))
        let frame = sources.current.pollCycle(includeR2: includeR2)
        if let r1 = frame.r1 {
            chargingFlag.value = r1.chargerEngaged
            // Hold R2 back only while the ramp is climbing. A charge started
            // right after a test or a replug can open with the ramp already
            // at 200-800 and then stall near 690 (20 and 22 Oct 2026): held
            // back on that, the cells stayed at 0 for the whole charge. After
            // a minute without change the ramp counts as stalled and R2 runs.
            let ramp = r1.endOfChargeRamp ?? 0
            endRampFlag.value = ramp > 0 && rampWatch.stillCycles(after: ramp) < 60
            reanimFlag.value = r1.reanimationActive
        }
        publish(frame: frame, cycle: n)
        scheduleNext(after: 1.0)
    }

    private nonisolated func scheduleNext(after delay: TimeInterval) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.runCycle()
        }
    }

    private nonisolated func publish(link: Link) {
        Task { @MainActor in
            if self.link != link { self.link = link }
        }
    }

    private nonisolated func publish(frame: SerialEngine.Frame, cycle: Int) {
        // Written here, on the serial queue, where the frame was parsed —
        // before anything decides what it means. Raw fields go in verbatim so
        // a decode can be revisited later without another bench session.
        Telemetry.shared.record(cycle: cycle,
                                port: nil,
                                simulated: sources.current.isSimulated,
                                loadCommandedOn: loadFlag.value,
                                r1: frame.r1, r2: frame.r2, sss: frame.sss)
        if sources.current.isSimulated { TrafficClock.shared.markSent(); TrafficClock.shared.markReceived() }
        Task { @MainActor in
            if let r1 = frame.r1 { self.r1 = r1; self.r1Cycle = cycle; self.lastUpdate = Date() }
            if let r2 = frame.r2 { self.r2 = r2; self.r2Cycle = cycle }
            if let sss = frame.sss { self.sss = sss; self.sssCycle = cycle }
            if let r2 = frame.r2 { self.appendIdle(r2.packVoltage) }
            if let r1 = frame.r1, r1.reanimationActive, let v = r1.slVoltage { self.appendSL(v) }
            self.noteLoadStateFrom(frame.r2, cycle: cycle)
            self.supervise()
        }
    }

    // MARK: Discharge supervision

    /// Whether the app should stop the load when the pack goes status-red.
    @Published var stopOnStatusRed = true
    /// How long status-red must persist before the load is stopped.
    ///
    /// Five minutes, and that figure is the author's own: his diagram carries
    /// the note "Takt 3 Sek mal 100 = 300 Sekunden bis" beside the delay that
    /// gates the shutdown — a three-second tick counted a hundred times.
    ///
    /// This was twenty seconds here, guessed. The difference is not cosmetic:
    /// a pack that flickers red would have been stopped four and a half
    /// minutes early, and every minute of a 2 A discharge is 0.033 Ah off the
    /// result.
    nonisolated static let redHoldSeconds: TimeInterval = 300
    private var redSince: Date?
    /// The cycle the last supervised R2 came from, so a frame is judged once
    /// rather than re-judged every second until the next one arrives.
    private var lastSupervisedCycle = 0
    /// How many separate R2 frames have come back red in a row.
    private var consecutiveRedFrames = 0
    /// Set when supervision stopped the load, so the UI can say why.
    @Published private(set) var stopReason: String?
    private var supervising = true

    /// No cell may go below this under load. See `supervise()`.
    /// Real volts (LiFePO4 minimum). The old "2.0" was on the wrong scale, a real 2.78 V.
    static let cellFloorVolts = 2.5

    /// Enforces the cutoff voltage and the status-red rule.
    ///
    /// The cutoff is not a device setting — in the original it is a GUI
    /// slider, and the software stops the load itself when the measured
    /// voltage reaches it. This does the same, on top of the SS01's own
    /// hardware floor at 40 V and its 15-second watchdog.
    private func supervise() {
        guard supervising, isDischarging else { return }

        // Near the end the pack falls about 0.6 V between two R2 reads, 25 s
        // apart, so a cutoff judged only on R2 stopped 0.5 V late on
        // 2026-10-18. SSS gives the voltage once a second; once it is within
        // 1.5 V of the cutoff, read the cells every cycle. The decision itself
        // stays on the cell sum.
        if let v = sss?.packVoltage, sssCycle >= r1Cycle - 2, v <= cutoffVoltage + 1.5 {
            wantR2.value = true
        }

        guard let r2 else { return }

        // Judge each R2 frame once.
        //
        // This used to run on every poll cycle, which meant the same cells
        // were judged up to sixty times over. That mattered for the
        // status-red hold in particular: the timer measured wall clock since
        // the first red reading, so one corrupted frame followed by silence
        // still tripped the shutdown when the clock ran out. The hold is
        // supposed to mean the pack stayed red, so it now counts frames.
        guard r2Cycle != lastSupervisedCycle else { return }
        lastSupervisedCycle = r2Cycle

        // A floor under every cell, independent of the pack cutoff. The
        // per-cell flag row turned out never to change (2026-10-18 audit), so
        // "status red" cannot protect a weak cell; this does. 2.0 V is the
        // dead-cell line for LiFePO4: a healthy pack never gets near it before
        // the cutoff, so results are unchanged, but one collapsing cell stops
        // the load. A cell reading 0 is "no answer", not a voltage.
        let answered = r2.cellsVolts.enumerated().filter { $0.element > 0 }
        if answered.count == r2.cellsVolts.count,
           let low = answered.min(by: { $0.element < $1.element }),
           low.element < Self.cellFloorVolts {
            stopLoad(because: String(format: "Cell C%d fell to %.2f V (floor %.1f V) — load stopped.",
                                     low.offset + 1, low.element, Self.cellFloorVolts))
            return
        }

        if r2.packVoltage <= cutoffVoltage {
            stopLoad(because: String(format: "Cutoff reached — pack fell to %.2f V (limit %.0f V)",
                                     r2.packVoltage, cutoffVoltage))
            return
        }

        guard stopOnStatusRed else {
            redSince = nil
            consecutiveRedFrames = 0
            return
        }

        if r2.cellsHealthy {
            redSince = nil
            consecutiveRedFrames = 0
            return
        }

        consecutiveRedFrames += 1
        if redSince == nil { redSince = Date() }
        // Both conditions: the pack has been red for long enough, and it was
        // red on more than one frame rather than on one bad read.
        if consecutiveRedFrames >= 2,
           let since = redSince,
           Date().timeIntervalSince(since) >= Self.redHoldSeconds {
            stopLoad(because: "Pack stayed status-red for \(Int(Self.redHoldSeconds / 60)) minutes — load stopped.")
        }
    }

    /// How much faster than real time a replayed run plays. One on hardware.
    var replayTimeScale: Double {
        guard isSimulated else { return 1 }
        let v = UserDefaults.standard.double(forKey: "replaySpeed")   // same flag as ReplayDevice
        return v > 0 ? v : 60
    }

    /// True when the app itself commanded the load on and nothing has
    /// contradicted that since.
    ///
    /// This used to read `r1?.testActive`, and that was wrong in a way that
    /// disabled most of the application. `R1` is the **SL02 charger's** status
    /// frame. The **SS01 load** is a separate box that answers `SSS`; the
    /// charger is not told what the load is doing and cannot report it.
    ///
    /// Caught at the bench on 2026-09-05. The SS01's fan was running, the pack
    /// was sagging 74.80 V → 70.40 V under 2 A, cells had dropped from 3.26 V
    /// to 3.06 V — and `R1[1]` sat at `0` throughout. Every chart, the elapsed
    /// clock, the amp-hour count, the waterfall and the whole recording
    /// trigger hang off this one boolean, so all of them stayed empty while a
    /// real discharge ran. Nothing was recorded.
    ///
    /// `SSS` does not offer a replacement. Comparing an idle frame against one
    /// taken under load, five of its twelve fields moved and not one of them is
    /// boolean:
    ///
    ///     word0  8279 → 8535     word3   638 →  416  (−35 %)
    ///     word1   754 →  736     word4   550 →   82  (−85 %)
    ///     word2   636 →  411     word5   538 →  625  (+16 %)
    ///
    /// (That comparison was once read as ruling word1 out as a 1 Hz pack
    /// voltage. Wrong: it was judged against an assumed ten counts per volt.
    /// Fitted instead, word1 = 3.852 x V + 466.4, and it is now the pack
    /// voltage on screen. See `SSSReading.packVoltage`.)
    ///
    /// **The load does report its own state, in `SSS` word 4.** That was
    /// missed on the day and found by re-reading `COVERAGE.md`, which already
    /// carried the author's own annotation of the two values — `78 = SS EIN`
    /// and `556 = SS AUS`. Both captures reproduce them: 82 with the load
    /// running, 550 with it off. So the device is asked first, and the
    /// commanded state is only the fallback for a frame that has not arrived
    /// or reads outside both bands.
    ///
    /// This matters beyond tidiness. Commanded state cannot see an SS01 that
    /// stopped on its own — the 15-second watchdog, the over-temperature
    /// cutoff, the 40 V floor — and capacity integrated across time when no
    /// current flowed is a fabricated number, which is what `RULES.md` §5
    /// exists to prevent. `noteLoadStateFrom(_:)` still watches the pack
    /// voltage recover as a second witness.
    var isDischarging: Bool { sss?.loadRunning ?? loadCommandedOn }

    /// True while the load state is the one we commanded rather than one the
    /// device reported, so the UI can mark it instead of implying it was
    /// measured.
    var loadStateInferred: Bool { sss?.loadRunning == nil }

    /// Set when a discharge command is sent, cleared when one stops it or when
    /// the pack tells us the load is no longer drawing.
    @Published private(set) var loadCommandedOn = false

    /// Serial-queue mirror of `loadCommandedOn`, for the telemetry record —
    /// which is written where the frame is parsed, off the main actor.
    private let loadFlag = AtomicFlag()

    /// Pack voltage the moment before the load was commanded on, and the poll
    /// cycle that command belongs to.
    private var packBeforeLoad: Double?
    private var loadStartCycle = 0
    private var recoveredFrames = 0

    /// How far the pack must climb back toward its pre-load voltage before we
    /// stop claiming the load is running.
    ///
    /// The observed sag under 2 A was 4.40 V, so half a volt is a wide margin
    /// against a stiff pack while still catching a load that has actually
    /// dropped out.
    private static let sagRecoveryVolts = 0.5
    /// R2 frames of recovery required. R2 arrives about every twenty seconds,
    /// so this is a minute of agreement, not one noisy read.
    private static let recoveryFramesToClear = 3

    /// Withdraws the commanded load state when the pack says the load is gone.
    ///
    /// The SS01 can stop without being told to: the 15-second watchdog, the
    /// over-temperature cutoff, the 40 V hardware floor, or the fuse. If that
    /// happens and we keep claiming a discharge, capacity keeps integrating
    /// 2 A against time in which no current flowed — a fabricated number, and
    /// exactly what `RULES.md` §5 exists to prevent.
    ///
    /// Voltage is the available witness. A pack under 2 A sits volts below
    /// where it rests, and the recovery when the load drops is immediate.
    private func noteLoadStateFrom(_ r2: SLSSProtocol.R2Reading?, cycle: Int) {
        // The device's own answer wins; this only covers frames where it does
        // not give one.
        guard sss?.loadRunning == nil else { return }
        guard loadCommandedOn, let r2, let before = packBeforeLoad else { return }
        // Only frames read after the command can say anything about it. R2 is
        // polled roughly every twenty cycles, so the frame in hand when the
        // load starts routinely predates it.
        guard cycle > loadStartCycle else { return }

        if r2.packVoltage >= before - Self.sagRecoveryVolts {
            recoveredFrames += 1
            if recoveredFrames >= Self.recoveryFramesToClear {
                setLoadCommanded(false)
                stopReason = String(format:
                    "Load stopped on its own — pack recovered to %.2f V against %.2f V before the load.",
                    r2.packVoltage, before)
            }
        } else {
            recoveredFrames = 0
        }
    }

    private func setLoadCommanded(_ on: Bool) {
        loadCommandedOn = on
        loadFlag.value = on
        recoveredFrames = 0
        if on {
            packBeforeLoad = r2?.packVoltage
            loadStartCycle = r2Cycle
        } else {
            packBeforeLoad = nil
        }
    }

    /// A rolling trace of pack voltage while connected, recording or not.
    ///
    /// The charts used to say "the chart fills once a test is running" and show
    /// nothing else, which is correct — an idle link is not a test, and
    /// `TestSession` must not log one as if it were. But it also meant that a
    /// bench with a pack sitting on it showed a blank rectangle, and the
    /// operator's obvious reading of a blank rectangle is that the app is
    /// broken. It was read that way on 2026-09-05, repeatedly, and it was not
    /// an unreasonable reading.
    ///
    /// So this exists alongside the session rather than inside it: a plain
    /// ring of recent readings that any screen may draw **dimmed and labelled
    /// as not-recording**. It is never written to the Library, never
    /// integrated into capacity, and is dropped the moment a real run starts,
    /// so there is no path by which it can be mistaken for a measurement.
    struct IdleSample: Identifiable {
        let id = UUID()
        let at: Date
        let volts: Double
    }
    @Published private(set) var idleTrace: [IdleSample] = []
    /// The SL02's own output voltage (R1[3]) while a reanimation runs, once
    /// a second. The original draws it as "Spannung SL" (2026-10-18).
    @Published private(set) var slTrace: [IdleSample] = []

    /// Half an hour at the `R2` rate, which is long enough to see a pack
    /// settle after a load comes off and short enough to stay cheap.
    private static let idleTraceSeconds: TimeInterval = 1800

    /// Which way the pack is going, and how fast, in volts per minute.
    ///
    /// A line on a chart answers "is this moving?" badly. Over ten minutes a
    /// charge climbs about a volt on an axis twenty-five volts tall, which is
    /// a slope of two pixels and indistinguishable from flat. The operator's
    /// question is not the shape, it is *rising, falling or steady, and how
    /// fast*, so that is computed and printed rather than left to be judged by
    /// eye off a nearly-horizontal line.
    ///
    /// Measured over the whole trace rather than the last two samples: cell
    /// readings quantise at 0.02 V per cell, so consecutive pack sums jump
    /// around by a few hundredths and a two-point slope is mostly noise.
    var idleTrend: (direction: String, voltsPerMinute: Double, span: TimeInterval)? {
        guard let first = idleTrace.first, let last = idleTrace.last else { return nil }
        let span = last.at.timeIntervalSince(first.at)
        guard span >= 60 else { return nil }
        let rate = (last.volts - first.volts) / (span / 60)
        // A pack at rest still wanders a few millivolts a minute. Below this it
        // is called steady rather than given a direction it does not have.
        let dead = 0.004
        let dir = rate > dead ? "rising" : (rate < -dead ? "falling" : "steady")
        return (dir, rate, span)
    }

    private func appendSL(_ volts: Double) {
        slTrace.append(IdleSample(at: Date(), volts: volts))
        let cutoff = Date().addingTimeInterval(-Self.idleTraceSeconds)
        slTrace.removeAll { $0.at < cutoff }
    }

    private func appendIdle(_ volts: Double) {
        // A run being recorded owns the chart; the idle trace steps aside and
        // clears, so nothing dim is left underneath a real measurement.
        guard !isDischarging else {
            if !idleTrace.isEmpty { idleTrace.removeAll() }
            return
        }
        // An all-zero R2 (pack unplugged, cable swapped, BMS asleep) is no
        // reading, not 0 V; drawn, it dropped the line to the floor (2026-10-20).
        guard volts > 5 else { return }
        idleTrace.append(IdleSample(at: Date(), volts: volts))
        let cutoff = Date().addingTimeInterval(-Self.idleTraceSeconds)
        if let first = idleTrace.first, first.at < cutoff {
            idleTrace.removeAll { $0.at < cutoff }
        }
    }

    /// Pack voltage for display: SSS word 1 once a second while its frame is
    /// fresh, otherwise the cell sum. Nil until either has arrived.
    ///
    /// The cutoff and the sag check deliberately keep using the cell sum
    /// (`r2.packVoltage`). Word 1 is right on average from 59.4 to 86 V (mean
    /// error under 0.2 V), but single readings during a discharge have been
    /// up to 2.75 V off the cell sum, and a stop decision should not rest on
    /// one of those.
    var packVoltage: Double? {
        if let v = sss?.packVoltage, sssCycle >= r1Cycle - 2 { return v }
        return r2?.packVoltage
    }

    /// Whether the pack is acceptable to the Segway, as far as we can tell.
    ///
    /// The original shows this as a green or red box and as a column beside
    /// the waterfall. Which field carries it is not decoded, so this is
    /// derived from the per-cell fault flags — an inference, and labelled as
    /// one wherever it is shown.
    var packStatusOK: Bool? { r2?.cellsHealthy }

    /// Read the cells on the next poll cycle (Lab quick check).
    func requestCellRead() { wantR2.value = true }

    /// Why the status is red, in measurements: the non-zero BMS fault fields
    /// and the sensors flagged not valid (IDEAS N20). Nil when green.
    var redReason: String? {
        guard let r2, !r2.cellsHealthy else { return nil }
        var parts = zip(SLSSProtocol.R2Reading.faultFields, r2.bmsFaultValues)
            .filter { $0.1 != 0 }.map { "field \($0.0) = \($0.1)" }
        let bad = r2.tempSensorValid.enumerated().filter { !$0.element }.map { "T\($0.offset + 1)" }
        if !bad.isEmpty { parts.append(bad.joined(separator: " ") + " not valid") }
        let cells = r2.cellFaults.enumerated().filter { $0.element }.map { String(format: "C%02d", $0.offset + 1) }
        if !cells.isEmpty { parts.append(cells.prefix(4).joined(separator: " ") + " flagged") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private func stopLoad(because reason: String) {
        Telemetry.shared.recordStop("supervision", reason: reason)
        supervising = false
        stopReason = reason
        run(.dischargeStop)
        // Re-arm once the device has had time to confirm the load is off.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self.supervising = true
            self.redSince = nil
            self.consecutiveRedFrames = 0
        }
    }
}

/// Holds the active device source. Touched only from the serial queue.
///
/// Real hardware is preferred whenever it is present; the replay source is
/// used only as a fallback so the app remains fully usable and testable when
/// the cable is not attached. Hardware is re-checked on every reconnect, so
/// plugging the adapter in switches back automatically.
final class SourceBox: @unchecked Sendable {
    private let hardware = SerialEngine()
    private let replay = ReplayDevice()
    private(set) var current: DeviceSource

    init() { current = hardware }

    func connectPreferringHardware() -> String? {
        // Dev flag `-replayOnly 1`: never open the serial port, so a preview
        // can run next to the real app while it charges or tests.
        if UserDefaults.standard.bool(forKey: "replayOnly") {
            current = replay
            return replay.connect()
        }
        if let path = hardware.connect() {
            current = hardware
            return path
        }
        current = replay
        return replay.connect()
    }
}

/// Monotonic counter, only touched from the serial queue.
final class Counter: @unchecked Sendable {
    private var n = 0
    func next() -> Int { n += 1; return n }
}

/// Minimal thread-safe boolean.
final class AtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); _value = newValue; lock.unlock() }
    }
}

/// How many poll cycles in a row the R1[11] ramp has kept the same value.
final class RampWatch: @unchecked Sendable {
    private let lock = NSLock()
    private var last = -1, still = 0
    func stillCycles(after value: Int) -> Int {
        lock.lock(); defer { lock.unlock() }
        if value == last { still += 1 } else { still = 0; last = value }
        return still
    }
}

/// Serial I/O, deliberately not actor-isolated. Every method here is called
/// only from `DeviceController.queue`, which serialises the poll loop against
/// user-initiated writes so a button press can never land mid-frame.
final class SerialEngine: @unchecked Sendable {
    struct Frame {
        var r1: SLSSProtocol.R1Reading?
        var r2: SLSSProtocol.R2Reading?
        var sss: SLSSProtocol.SSSReading?
    }

    private let port = SerialPort()
    private var openPath: String?
    /// When it is next worth scanning for an adapter.
    ///
    /// Probing costs an open plus a read timeout per candidate, and it was
    /// happening on every poll cycle. With one unrelated USB serial device
    /// attached that is a second and a half of every cycle spent talking to
    /// something that is not the battery — which is why replay ran slower than
    /// its own clock. A plug-in is still picked up within a few seconds.
    private var nextProbe = Date.distantPast
    private static let probeInterval: TimeInterval = 5

    /// Returns the connected device path, opening the port if needed.
    ///
    /// Candidates are probed rather than trusted: the adapter is only
    /// accepted once it answers `R1` with a well-formed frame. A Mac can have
    /// several USB serial devices attached (phones, dev boards), and blindly
    /// taking the first one both fails to find the battery and writes
    /// protocol commands at something unrelated.
    func connect() -> String? {
        if let path = openPath, FileManager.default.fileExists(atPath: path) {
            return path
        }
        port.close()
        openPath = nil

        guard Date() >= nextProbe else { return nil }
        nextProbe = Date().addingTimeInterval(Self.probeInterval)

        for path in SerialEngine.candidatePorts() {
            guard (try? port.open(path: path)) != nil else { continue }
            // Give the adapter a moment after open before probing.
            if let reply = exchange("R1", timeout: 1.5), reply.contains("=R1") {
                openPath = path
                return path
            }
            port.close()
        }
        return nil
    }

    /// FTDI-style adapters first — that is what the SL02/SS01 cable uses.
    static func candidatePorts() -> [String] {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
        let serial = entries.filter { $0.hasPrefix("cu.usbserial") }.sorted()
        let modem = entries.filter { $0.hasPrefix("cu.usbmodem") }.sorted()
        return (serial + modem).map { "/dev/" + $0 }
    }

    func close() {
        port.close()
        openPath = nil
    }

    /// Sends a command and returns its reply line.
    func exchange(_ command: String, timeout: TimeInterval = 2.0) -> String? {
        port.write(command)
        TrafficClock.shared.markSent()
        let reply = port.readLine(timeout: timeout)
        if reply != nil { TrafficClock.shared.markReceived() }
        return reply
    }

    /// SS01 watchdog feed. The load shuts off if it hears nothing for fifteen
    /// seconds, so this goes out on its own timer regardless of UI state and
    /// regardless of how the poll cycle is doing. No reply is expected; the
    /// short read drains any stray bytes so they cannot desynchronise the next
    /// command.
    func keepalive() {
        guard openPath != nil else { return }
        port.write("SSW89")
        TrafficClock.shared.markSent()
        _ = port.readLine(timeout: 0.2)
    }

    func pollCycle(includeR2: Bool) -> Frame {
        var frame = Frame()
        frame.r1 = SLSSProtocol.parseR1(exchange("R1"))
        frame.sss = SLSSProtocol.parseSSS(exchange("SSS"))
        if includeR2 {
            frame.r2 = SLSSProtocol.parseR2(exchange("R2"))
        }
        return frame
    }
}


/// When the last command went out and the last reply came in, for the
/// original's "Daten Abfrage" Senden / Empfang lamps (IDEAS N2). Written on the
/// serial queue, read by the UI ten times a second; a lock keeps it simple.
final class TrafficClock: @unchecked Sendable {
    static let shared = TrafficClock()
    private let lock = NSLock()
    private var sent = Date.distantPast
    private var received = Date.distantPast

    func markSent() { lock.lock(); sent = Date(); lock.unlock() }
    func markReceived() { lock.lock(); received = Date(); lock.unlock() }
    var times: (sent: Date, received: Date) { lock.lock(); defer { lock.unlock() }; return (sent, received) }
}
