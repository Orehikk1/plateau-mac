import Foundation

/// Battery identity, entered by the operator, plus the date the original
/// derives from the serial number.
struct BatteryInfo: Codable, Equatable {
    var serial: String = ""
    var revision: String = ""
    var customer: String = ""
    var tester: String = ""

    /// Manufacturing date, decoded from the serial number.
    ///
    /// The format is a letter prefix, then `MMDDYY`, then a sequence number:
    /// `C` `11` `22` `07` `00060` is 22 November 2007. Revision is not
    /// derivable from the serial and stays manual.
    ///
    /// Checked against both packs whose date the vendor's own software
    /// displays: a full serial (C + 11 digits) on his Entladen screenshot, which his app
    /// reads as Tag 22 / Monat 11 / Jahr 2007, and `c02221412345` in his
    /// Protokoll explanation, shown as Baujahr 2014.
    ///
    /// The rule here before this was wrong, and wrong in a way that looked
    /// right: it read the month from roughly the correct place and invented
    /// the day and year from the wrong digits, so it produced plausible dates
    /// like 20.02.2070 and 21.02.2041 for those two packs. It was never
    /// checked against a pack whose date was known. Any archived record
    /// written before this fix carries a `packYear` from the old rule.
    var derivedDate: (day: Int, month: Int, year: Int)? {
        let body = serial.drop { $0.isLetter }
        let digits = body.filter(\.isNumber)
        guard digits.count >= 6 else { return nil }
        let d = Array(digits)
        func pair(_ i: Int) -> Int { Int(String(d[i...(i + 1)])) ?? 0 }
        let month = pair(0), day = pair(2), year = 2000 + pair(4)
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        return (day, month, year)
    }

    var dateText: String {
        guard let d = derivedDate else { return unknownValue }
        return String(format: "%02d.%02d.%04d", d.day, d.month, d.year)
    }

    /// The original shows just the year in its `Akku Baujahr` field.
    var yearText: String { derivedDate.map { String($0.year) } ?? unknownValue }

    /// What is wrong with the serial as typed so far, or nil if nothing is.
    ///
    /// A serial is the key every archived test is matched on, so a typo does
    /// not fail loudly — it quietly starts a second history for a pack that
    /// already had one, and nobody finds out until a re-test three years later
    /// shows no past. That is precisely the case this app exists to serve, so
    /// the serial is checked while it is being typed rather than accepted and
    /// regretted.
    ///
    /// Checked against the archive: 52 real serials from the vendor's own
    /// printed protocols all satisfy this shape, and their decoded years match
    /// his printed `Akku Baujahr` on 31 of the 32 sheets where OCR could read
    /// both.
    var serialProblem: String? {
        let trimmed = serial.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let digits = trimmed.drop { $0.isLetter }.filter(\.isNumber)
        if digits.count < 6 {
            return "Too short — a serial carries at least MMDDYY after the letter."
        }
        if derivedDate == nil {
            let d = Array(digits)
            let month = Int(String(d[0...1])) ?? 0
            let day = Int(String(d[2...3])) ?? 0
            if !(1...12).contains(month) { return "Month \(month) is not a real month — check digits 1-2." }
            if !(1...31).contains(day) { return "Day \(day) is not a real day — check digits 3-4." }
            return "Does not decode to a build date."
        }
        // Segway PT packs of this family run roughly 2006-2016. A date well
        // outside that is far more likely a typo than a real pack.
        if let y = derivedDate?.year, y < 2005 || y > 2020 {
            return "Decodes to \(y), which is outside the range these packs were built."
        }
        return nil
    }
}

/// One second-by-second sample.
struct Sample: Identifiable {
    let id = UUID()
    let time: Date
    /// Seconds into the run. Not the same as wall clock while replaying, and
    /// this is what every chart plots against — plotting against the sample
    /// index instead squashes a replayed run into the first minute.
    let elapsed: TimeInterval
    let packVoltage: Double?
    let cellsVolts: [Double]
    let tempsRaw: [Int]
    let ah: Double

    var minutes: Double { elapsed / 60 }
}

/// One minute-by-minute row, which is what every diagram on the report page
/// is built from.
///
/// The vendor documents this rate directly: measurements are recorded once
/// per minute during discharge, one row per minute in the waterfall.
struct MinuteRow: Identifiable {
    let id = UUID()
    let minute: Int
    /// Twenty-three cell percentages on the vendor's 0–130 scale.
    let cellPercents: [Double]
    /// Pack acceptable to the Segway.
    let statusOK: Bool
    /// Amp-hours drawn by the end of this minute.
    let ah: Double
    /// Charge indicator, 0–8, or nil when the pack is not reporting charge.
    let keyLevel: Int?
    /// T1–T4 then TS, in degrees.
    let tempsCelsius: [Double]
}

/// A recorded test.
///
/// Recording follows the device's own test-active flag rather than running
/// continuously. An idle connection is not a test, and logging one as if it
/// were is what made earlier numbers untrustworthy.
@MainActor
final class TestSession: ObservableObject {

    @Published var info = BatteryInfo()
    @Published private(set) var samples: [Sample] = []
    @Published private(set) var rows: [MinuteRow] = []
    @Published private(set) var startedAt: Date?
    @Published private(set) var endedAt: Date?
    @Published private(set) var isRecording = false

    /// The original gates recording on pack voltage: its Steuerung page has a
    /// lamp labelled `Rec ab 76V`. A run that starts below that is not a
    /// comparable full-capacity test.
    @Published var recordGateVolts: Double = 76.0
    @Published var enforceRecordGate = true
    /// Set when a run was refused because the pack started below the gate.
    @Published private(set) var gateBlockedAt: Double?

    /// How much faster than real time the run is being played.
    ///
    /// One against real hardware, which is the only case that matters for a
    /// measurement. Replay sets it higher so a two-and-a-half hour discharge
    /// can be watched end to end, and the header says REPLAY throughout.
    /// Elapsed time, capacity and the minute rows all follow it, so a replayed
    /// run reads as the run it is playing rather than as the wall clock.
    @Published var timeScale: Double = 1

    /// Amp-hours at the moment the pack first went and stayed status-red.
    ///
    /// The vendor distinguishes two figures and they mean different things.
    /// `Ah bis Status rot` is the normal measurement, where the load stops at
    /// status red or at the cutoff voltage. `Ah alles` is what you get if you
    /// disable stop-on-red and run to the cutoff regardless.
    @Published private(set) var ahAtStatusRed: Double?
    /// BMS fault fields seen non-zero during the run ("field 4 = 128"), and
    /// the temperature sensors (1-4) the BMS flagged not valid. For the PDF
    /// (owner 2026-10-20: say which sensor is dead).
    private(set) var bmsFaultsSeen: [String] = []
    private(set) var sensorsNotValid: Set<Int> = []
    /// Status at the first cell read of the run; false = red before it began.
    private(set) var greenAtStart: Bool?
    private(set) var ahAt68: Double?

    private var lastRowAt: Date?
    private var redSince: Date?
    /// Consecutive frames reporting the load as off.
    ///
    /// A run used to end on the first frame that said so, which meant one
    /// dropped or garbled R1 discarded a two-and-a-half hour measurement and
    /// silently started a new one. The device reports once a second, so three
    /// frames is three seconds — short enough to be honest about when the run
    /// ended, long enough that a single bad read cannot throw the test away.
    private var inactiveFrames = 0
    private var firstInactiveAt: Date?
    private static let inactiveFramesToEnd = 3
    /// True until the load has been seen off at least once, so a run that was
    /// already going when the app started is never recorded as a measurement.
    private var joinedRunInProgress = true
    /// Set when a run was refused for that reason.
    @Published private(set) var joinedInProgress = false
    /// Pack voltage last seen while the load was off.
    ///
    /// This is what the record gate is judged on. Judging it on the voltage
    /// after the load is already running cannot work: a pack sags the moment
    /// two amps come out of it, and the vendor's own reference curve is under
    /// 76 V one second in. So a gate applied post-load refuses every run,
    /// including the good ones. "Rec ab 76V" is a precondition on the resting
    /// pack, not a condition on the run.
    private var restingPackVoltage: Double?
    private var lastKeyLevel: Int?
    private var lastTemps: [Double] = []

    /// The SS01 is a constant-current sink and the manual states the discharge
    /// runs at a constant 2 A, which is why the protocol carries no current
    /// field. Confirmed four independent ways: the manual's own text, a real
    /// completed test of ~2.5 h reporting 5.00 Ah, the vendor's two reference
    /// curve files read at 1 Hz, and a screenshot at 18.1 s showing 0,01 Ah.
    static let dischargeCurrent = 2.0

    /// The figure printed on every Segway pack. Cells improved over time, so
    /// results above 100 % are normal — the vendor's own example shows 111 %.
    static let referenceCapacityAh = 5.2

    var currentAmps: Double? { isRecording ? Self.dischargeCurrent : nil }

    var elapsed: TimeInterval {
        guard let startedAt else { return 0 }
        return (endedAt ?? Date()).timeIntervalSince(startedAt) * timeScale
    }

    var elapsedText: String {
        let t = Int(elapsed)
        return String(format: "%02d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
    }

    /// Capacity drawn, integrated from the known constant current.
    var measuredAh: Double? {
        guard elapsed > 0 else { return nil }
        return Self.dischargeCurrent * (elapsed / 3600)
    }

    /// `Ah alles` — everything drawn, regardless of when status went red.
    var ahAll: Double? { measuredAh }

    /// `Ah bis Status rot` — the normal measurement. Falls back to the total
    /// while the pack has never gone red, which is the case for a healthy run
    /// that ends on the cutoff voltage.
    /// A pack already red at its first reading has no "Ah to status red":
    /// the count would stop 5 minutes in (0.17 Ah on 2026-10-20). Such a
    /// run is judged on its total, and `wentStatusRed` says why.
    var ahToStatusRed: Double? { ahAtStatusRed ?? measuredAh }

    /// Energy, integrated properly as measured voltage times the known
    /// current over time rather than assumed from a nominal voltage.
    private(set) var wattHoursAccumulated: Double = 0
    var wattHours: Double? { wattHoursAccumulated > 0 ? wattHoursAccumulated : nil }

    /// Capacity as a percentage of the 5.2 Ah reference.
    var capacityPercent: Double? { ahToStatusRed.map { $0 / Self.referenceCapacityAh * 100 } }

    /// Range estimates on the manufacturer's baselines: a 5.2 Ah pack gives
    /// 38 km on an i2 at 1.03 bar and 18 km on an x2 at 0.275 bar.
    ///
    /// The vendor's on-screen text says 19 km for the x2. Eighteen is used
    /// because it reproduces every known result exactly and nineteen
    /// reproduces none: 5.778 Ah shows 20 km, and 4.76 Ah shows 16 km. The
    /// discrepancy is recorded rather than quietly fitted — see `AUDIT.md`.
    var rangeI2: Int? { ahToStatusRed.map { Int(($0 / Self.referenceCapacityAh * 38).rounded()) } }
    var rangeX2: Int? { ahToStatusRed.map { Int(($0 / Self.referenceCapacityAh * 18).rounded()) } }

    /// The curve, thinned for drawing.
    ///
    /// `samples` gains a point every second and three screens each plot all of
    /// them, so a two-and-a-half hour run asks SwiftUI Charts to lay out about
    /// nine thousand marks per series, every second, on top of two reference
    /// curves. The app becomes unresponsive well before the run ends — and it
    /// did, at about twenty-five minutes into the first real discharge, badly
    /// enough that button presses were dropped.
    ///
    /// Every sample is still kept: the CSV, the energy integration and the
    /// archived record all use the full set. Only the drawing is thinned, and
    /// at these densities a pack-voltage curve loses nothing visible — the
    /// chart is a few hundred points wide in pixels anyway.
    ///
    /// The most recent sample is always included, so the live end of the trace
    /// is exact rather than up to a stride behind.
    /// The pack line for the chart: a 15-second running median, then at
    /// most 500 points. SSS word 1 comes once a second in ~0.26 V steps with
    /// single-reading dips, which drew a jagged staircase (owner 2026-10-20).
    /// The recording and the Wh figure keep the raw readings.
    var smoothedPack: [(x: Double, v: Double)] {
        let raw = samples.compactMap { s in s.packVoltage.map { (x: s.minutes, v: $0) } }
        guard raw.count > 2 else { return raw }
        let h = 7
        var out: [(x: Double, v: Double)] = []
        let step = max(1, raw.count / 500)
        var i = 0
        while i < raw.count {
            let w = raw[max(0, i - h)...min(raw.count - 1, i + h)].map(\.v).sorted()
            out.append((x: raw[i].x, v: w[w.count / 2]))
            i += step
        }
        if let last = raw.last, out.last?.x != last.x {
            let w = raw.suffix(h + 1).map(\.v).sorted()
            out.append((x: last.x, v: w[w.count / 2]))
        }
        return out
    }

    var plotSamples: [Sample] {
        let limit = 500
        guard samples.count > limit else { return samples }
        let stride = Double(samples.count) / Double(limit)
        var out: [Sample] = []
        out.reserveCapacity(limit + 1)
        var i = 0.0
        while Int(i) < samples.count {
            out.append(samples[Int(i)])
            i += stride
        }
        if let last = samples.last, out.last?.id != last.id { out.append(last) }
        return out
    }

    // MARK: - Ingest

    /// - Parameter loadRunning: whether the electronic load is running.
    ///   Supplied by the controller rather than read from `r1.testActive`,
    ///   which is the **charger's** flag and stays `0` for the whole of a
    ///   discharge. Reading it here meant a real 2 A discharge — fan running,
    ///   pack sagging four volts — recorded nothing at all. See
    ///   `DeviceController.isDischarging`.
    /// `packVoltage` is the once-a-second voltage from SSS word 1 when the
    /// device has a fresh one (`DeviceController.packVoltage`). The energy
    /// integral and the curve use it, as the original does; without it they
    /// fall back to the cell sum, which only moves when R2 is read. The record
    /// gate keeps judging on the cell sum.
    func ingest(r1: SLSSProtocol.R1Reading?, r2: SLSSProtocol.R2Reading?,
                r1Cycle: Int = 0, r2Cycle: Int = 0,
                loadRunning: Bool? = nil,
                packVoltage: Double? = nil) {
        guard r1 != nil else { return }
        // A 2-minute quick check (LAB / Bench CHECK) is not a test run.
        if QuickCheck.shared.running { return }
        let active = loadRunning ?? false

        if active && !isRecording {
            // A run already under way when the app attached cannot be
            // measured: capacity here is the constant current integrated over
            // elapsed time, and we do not know how much time we missed. The
            // hardware carries on; we simply refuse to report a number that
            // would be wrong by however long we were not watching.
            if joinedRunInProgress {
                joinedInProgress = true
                return
            }
            // The original's Rec ab 76V gate. A pack that starts lower is
            // still discharged by the hardware — we simply do not record it
            // as a capacity measurement, and say why.
            //
            // The gate has to be judged on cells read *after* the load
            // started. R2 is polled about every twenty cycles, so the frame in
            // hand when the load starts can easily predate it — and judging a
            // fresh run on the tail of the previous one refuses runs that
            // should have been recorded.
            if enforceRecordGate, let resting = restingPackVoltage, resting < recordGateVolts {
                gateBlockedAt = resting
                return
            }
            beginRun()
        } else if !active && isRecording {
            // The run ended when the device first said so, not when the
            // debounce finished counting. Using the later moment adds the
            // debounce window to the elapsed time, and elapsed time is what
            // capacity is integrated from.
            if inactiveFrames == 0 { firstInactiveAt = Date() }
            inactiveFrames += 1
            if inactiveFrames >= Self.inactiveFramesToEnd {
                endedAt = firstInactiveAt ?? Date()
                isRecording = false
                archiveIfWorthKeeping()
            }
        } else if active {
            inactiveFrames = 0
            firstInactiveAt = nil
        }

        // Remember what the pack reads at rest, for the gate above, and note
        // that we have now seen the load off — so the next start is a run we
        // watched from the beginning.
        if !active {
            joinedRunInProgress = false
            joinedInProgress = false
            if let v = r2?.packVoltage { restingPackVoltage = v }
        }

        // Frames inside the end-of-run debounce are not part of the run. The
        // load is already off: counting them added energy that was never
        // drawn, and left the record's final voltage and lowest cell at the
        // rebound values (2026-10-18: 2.60 V saved, 2.48 V under load).
        guard isRecording, active else { return }

        let now = Date()

        // Energy: current is a known constant, voltage is measured, so this
        // is a real V·I·dt accumulation rather than a nominal estimate.
        let volts = packVoltage ?? r2?.packVoltage
        if let v = volts, let last = samples.last?.time {
            let dt = now.timeIntervalSince(last)
            if dt > 0 && dt < 10 {
                wattHoursAccumulated += v * Self.dischargeCurrent * (dt * timeScale / 3600)
            }
        }

        let ah = measuredAh ?? 0
        // The Balance 68 figure of a run that goes deeper: Ah at the first
        // real 68 V (cell sum, as the cutoff judges).
        if ahAt68 == nil, let v = r2?.packVoltage, v > 40, v <= 68 { ahAt68 = ah }

        // Charge indicator, 0–8, the same eight bars the Segway's key shows.
        //
        // From the BMS charge byte, R2[14], scaled the way the original's
        // staircase steps (fitted 2026-10-19, within one bar). It used to come
        // from `R1[3]`, which is a voltage, and before that stayed empty.
        if let bars = r2?.keyBars { lastKeyLevel = bars }

        if let r2 { lastTemps = r2.tempsCelsius + (r2.systemTempCelsius.map { [$0] } ?? []) }

        // Status-red, with the author's own hold: three seconds counted a
        // hundred times, five minutes. A brief red does not mark the run.
        let healthy = r2?.cellsHealthy ?? true
        if let r2 {
            if greenAtStart == nil { greenAtStart = r2.cellsHealthy }
            for (i, v) in zip(SLSSProtocol.R2Reading.faultFields, r2.bmsFaultValues) where v != 0 {
                let f = "field \(i) = \(v)"
                if !bmsFaultsSeen.contains(f) { bmsFaultsSeen.append(f) }
            }
            for (k, ok) in r2.tempSensorValid.enumerated() where !ok { sensorsNotValid.insert(k + 1) }
        }
        if healthy {
            redSince = nil
        } else if redSince == nil {
            redSince = now
        } else if ahAtStatusRed == nil, greenAtStart == true,
                  now.timeIntervalSince(redSince!) >= DeviceController.redHoldSeconds / timeScale {
            ahAtStatusRed = ah
        }

        // One row per minute of the run, matching the original's own
        // recording rate.
        if let r2, r2.cellsRaw.count == 23,
           lastRowAt == nil || now.timeIntervalSince(lastRowAt!) >= 60 / timeScale {
            lastRowAt = now
            rows.append(MinuteRow(
                minute: rows.count + 1,
                cellPercents: r2.cellPercents,
                statusOK: healthy,
                ah: ah,
                keyLevel: lastKeyLevel,
                tempsCelsius: lastTemps
            ))
            if rows.count > 600 { rows.removeFirst() }
        }

        samples.append(Sample(
            time: now,
            elapsed: elapsed,
            packVoltage: volts,
            cellsVolts: r2?.cellsVolts ?? [],
            tempsRaw: r2?.tempsRaw ?? [],
            ah: ah
        ))
        // One sample a second for four hours, bounded.
        if samples.count > 15_000 { samples.removeFirst(samples.count - 15_000) }
    }

    private func beginRun() {
        startedAt = Date()
        endedAt = nil
        samples.removeAll()
        rows.removeAll()
        lastRowAt = nil
        redSince = nil
        ahAtStatusRed = nil
        bmsFaultsSeen = []
        sensorsNotValid = []
        greenAtStart = nil
        ahAt68 = nil
        gateBlockedAt = nil
        joinedInProgress = false
        inactiveFrames = 0
        firstInactiveAt = nil
        wattHoursAccumulated = 0
        isRecording = true
    }

    /// Discards the run. Only the operator does this.
    func reset() {
        startedAt = nil
        endedAt = nil
        samples.removeAll()
        rows.removeAll()
        lastRowAt = nil
        redSince = nil
        ahAtStatusRed = nil
        bmsFaultsSeen = []
        sensorsNotValid = []
        greenAtStart = nil
        ahAt68 = nil
        gateBlockedAt = nil
        wattHoursAccumulated = 0
        isRecording = false
        restingPackVoltage = nil
    }

    // MARK: - Archiving

    /// Whether the finished run is worth putting in the library.
    ///
    /// A run of a few seconds is a mis-press, not a measurement. Ten minutes
    /// is the shortest thing that could plausibly be a real test of a very
    /// dead pack, and it is far below any healthy result.
    static let minimumArchivedMinutes = 10

    /// Set when a finished run was archived, so the UI can say where it went.
    @Published private(set) var archived: StoredTest?
    /// Set when a finished run was deliberately not archived, and why.
    @Published private(set) var notArchivedReason: String?

    private func archiveIfWorthKeeping() {
        guard rows.count >= Self.minimumArchivedMinutes else {
            notArchivedReason = "Run was \(rows.count) minute\(rows.count == 1 ? "" : "s") long — too short to be a measurement, so it was not added to the library."
            return
        }
        let test = makeStoredTest()
        BatteryLibrary.shared.save(test, samplesCSV: csv())
        archived = test
        notArchivedReason = nil
    }

    /// Saves the current run to the library on demand.
    @discardableResult
    func archiveNow() -> StoredTest? {
        guard !rows.isEmpty else {
            notArchivedReason = "Nothing recorded yet."
            return nil
        }
        let test = makeStoredTest()
        BatteryLibrary.shared.save(test, samplesCSV: csv())
        archived = test
        notArchivedReason = nil
        return test
    }

    /// Everything needed to interpret this result years from now.
    func makeStoredTest() -> StoredTest {
        let cells = samples.last?.cellsVolts ?? []
        // Sensors the BMS flagged not valid read nonsense (40.7 °C in a cool
        // room, 2026-10-20); they must not become the "highest temperature".
        let temps = rows.flatMap { r in r.tempsCelsius.enumerated().filter { !sensorsNotValid.contains($0.offset + 1) }.map(\.element) }
        return StoredTest(
            serial: info.serial,
            revision: info.revision,
            customer: info.customer,
            tester: info.tester,
            packYear: info.derivedDate?.year,
            startedAt: startedAt ?? Date(),
            endedAt: endedAt ?? Date(),
            durationSeconds: elapsed,
            ahToStatusRed: ahToStatusRed ?? 0,
            ahTotal: ahAll ?? 0,
            wattHours: wattHours ?? 0,
            capacityPercent: capacityPercent ?? 0,
            rangeI2Km: rangeI2 ?? 0,
            rangeX2Km: rangeX2 ?? 0,
            finalPackVoltage: samples.last?.packVoltage,
            cellSpreadVolts: cells.isEmpty ? nil : (cells.max()! - cells.min()!),
            minCellVolts: cells.min(),
            maxCellVolts: cells.max(),
            maxPackTempCelsius: temps.max(),
            wentStatusRed: ahAtStatusRed != nil || greenAtStart == false,
            dischargeCurrentAmps: Self.dischargeCurrent,
            referenceCapacityAh: Self.referenceCapacityAh,
            cutoffVolts: archiveCutoffVolts,
            recordGateVolts: recordGateVolts,
            wasReplay: timeScale != 1,
            appVersion: BatteryLibrary.appVersion,
            minutes: rows.map {
                StoredTest.StoredMinute(minute: $0.minute, ah: $0.ah, statusOK: $0.statusOK,
                                        keyLevel: $0.keyLevel, cellPercents: $0.cellPercents,
                                        tempsCelsius: $0.tempsCelsius)
            },
            bmsFaults: bmsFaultsSeen.isEmpty ? nil : bmsFaultsSeen,
            tempSensorsNotValid: sensorsNotValid.isEmpty ? nil : sensorsNotValid.sorted(),
            redAtStart: greenAtStart.map { !$0 },
            ahToBalance68: ahAt68
        )
    }

    /// The cutoff in force for this run. Set by the controller when a run
    /// begins, so the archived record says what actually ended the test.
    var archiveCutoffVolts: Double = 60

    // MARK: - Export

    /// Second-by-second CSV of the run.
    func csv() -> String {
        var out = "timestamp,elapsed_s,pack_voltage_V,ah,"
        out += (1...23).map { "cell\($0)_V" }.joined(separator: ",")
        out += ",t1_raw,t2_raw,t3_raw,t4_raw\n"
        let fmt = ISO8601DateFormatter()
        let start = startedAt ?? Date()
        for s in samples {
            let cells = (0..<23).map { i in
                s.cellsVolts.count > i ? String(format: "%.3f", s.cellsVolts[i]) : ""
            }.joined(separator: ",")
            let temps = (0..<4).map { i in
                s.tempsRaw.count > i ? String(s.tempsRaw[i]) : ""
            }.joined(separator: ",")
            let v = s.packVoltage.map { String(format: "%.3f", $0) } ?? ""
            let el = Int(s.time.timeIntervalSince(start))
            out += "\(fmt.string(from: s.time)),\(el),\(v),\(String(format: "%.4f", s.ah)),\(cells),\(temps)\n"
        }
        return out
    }
}
