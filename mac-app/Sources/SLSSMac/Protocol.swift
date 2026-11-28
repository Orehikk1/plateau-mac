import Foundation

/// Frame parsing and field decode for the SL02 / SS01 serial protocol.
///
/// Transport is FTDI USB serial at 9600 8N1. The host sends `CMD\r` and the
/// device answers `field;field;...;=CMD\r`.
///
/// The full protocol reference, including confidence levels and what is still
/// unknown, lives in `PROTOCOL.md`. Only what the code needs is repeated here.
enum SLSSProtocol {

    // MARK: - R1, 14 fields

    struct R1Reading {
        /// field0. Charge mode. Confirmed three ways: the command, the
        /// device's reply, and the state change that follows.
        let chargeMode: String        // "2A" or "0.6A"
        /// field1. Charger engaged: 1 in every charge frame, 0 in every
        /// discharge, idle and reanimation frame (about 80,000 frames,
        /// 2026-09 to 2026-10-18). It was called "test active" until the
        /// 2026-10-18 audit. It says nothing about the load.
        let chargerEngaged: Bool
        /// field2. SL02 temperature, raw. Not a charge voltage, which is what
        /// it was first read as: it moves inversely to heat, it sat below the
        /// pack voltage all through a charge, and the original shows
        /// `SL02 Temp 27 °C` against 692. One anchor is not a scale, so it is
        /// shown raw.
        let sl02TempRaw: Int
        /// SL02 temperature in °C, by the original's own chain (traced in
        /// its circuit 2026-10-19): 1024 - raw ("umdrehen"), / 13, then x 1.7
        /// ("Linearisierung": x 0.7 added back), - 16 ("Reduzieren für
        /// 25 °C"). 692 gives 27.4 °C; the original showed 27 °C.
        var sl02TempCelsius: Double { Double(1024 - sl02TempRaw) / 13.0 * 1.7 - 16.0 }
        /// field3. The pack voltage as the SL02 measures it, on the same raw
        /// scale as `SSS` word 1 but ten times finer: across 13,000 frames on
        /// three packs, `R1[3] = 10.04 x word1 - 25`. 0 whenever the charger
        /// is not engaged, and for a cycle or two after each `R2` read.
        ///
        /// It was read as "present charge in mAh" until 2026-10-18, because a
        /// full pack reads about 7900, just under `R1[13]`'s 8000. That was a
        /// coincidence of scale. During reanimation it climbed 2530 to 6501
        /// with the pack's output still closed; the original plots exactly
        /// this as "Spannung SL".
        let slVoltageRaw: Int?
        /// field8. Reanimation active.
        let reanimationActive: Bool
        /// field9. Minutes of the last reanimation: 1, 2, … 7 a minute apart
        /// on 2026-10-18, kept after the run ends and across a pack replug.
        /// 0 if the hardware has not reanimated since power-up.
        let reanimationMinutes: Int
        /// field10. Only moves during reanimation, climbing about 1450 per
        /// second. Zero everywhere else across a three-hour capture.
        let reanimationPulses: Int?
        /// field11. End-of-charge ramp. Once the pack is full it climbs from 0
        /// to 3000 in about fifteen seconds, faster and faster, and the charge
        /// stops at 3000. An R2 read resets it to 0 and the ramp starts over.
        /// Seen on 2026-10-17; the 2026-09-08 charge ended at 3000 too.
        let endOfChargeRamp: Int?
        /// field13. Rated capacity in mAh.
        let ratedCapacityMah: Int?
        /// field13: the SL02's "V_Grenze" calibration value, 8000 or 8600.
        /// The original labels it "Kalibrier-Daten V_Grenze", shows it / 100,
        /// lights a lamp when it is 8000, and has a switch that writes the
        /// other value with the command `KVG8600` / `KVG8000` (not used by
        /// this app: it changes the charger's calibration). It is not the
        /// end-of-charge voltage: packs charge to 86-87 V while it reads
        /// 8000. It was read as a rated capacity of 8000 mAh before.
        var chargeVoltageLimit: Double? { ratedCapacityMah.map { Double($0) / 100 } }
        /// field7: the charger's PWM value ("PWM-Wert"), 49-53 while charging.
        var chargerPWM: Int? { rawFields.count > 7 ? Int(rawFields[7]) : nil }
        /// field12: balancing ("Balanc"); 1 only at the end of a charge.
        var balancing: Bool { rawFields.count > 12 && rawFields[12] == "1" }
        let rawFields: [String]

        /// True once the hardware has reanimated since power-up.
        var reanimationAttempted: Bool { reanimationMinutes > 0 }

        /// `slVoltageRaw` in volts, through the `SSS` word 1 fit. Nil when
        /// the charger is not reporting it. Shown as a second reading of the
        /// pack while charging; not used for any decision.
        var slVoltage: Double? {
            guard let raw = slVoltageRaw, raw > 0 else { return nil }
            // R1[3] = 10.04 x SSS word 1 - 25, and word 1 / 10 is volts.
            let v = (Double(raw) + 25) / 100.4
            return (20...100).contains(v) ? v : nil
        }
    }

    // MARK: - R2, 72 fields

    struct R2Reading {
        /// field8. TS, the pack's system temperature, raw.
        ///
        /// Found by correlating every undecoded field against the mean of the
        /// four physical sensors: it scores r = 0.906, over a range of
        /// 173–232 against their 168–222. It took no part in deriving the
        /// temperature scale, so its landing in the same band under that
        /// scale is independent corroboration.
        let systemTempRaw: Int?
        /// fields 15…37. Twenty-three cell voltages, raw.
        let cellsRaw: [Int]
        /// fields 38…60. Twenty-three per-cell flags.
        ///
        /// The original labels this row `Fehler (bei rot)` — error, when red —
        /// so these are fault flags, not balance flags as previously
        /// documented. Every frame captured so far reads 1 on a healthy pack.
        let cellFlags: [String]
        /// fields 61…64. T1–T4, the four physical pack sensors, raw.
        let tempsRaw: [Int]
        let rawFields: [String]

        /// Cell voltage: 2.0 V + raw x 7.8125 mV (raw / 128), the constant in
        /// the original's own Delta001 macro. Until 2026-10-20 this read raw / 50,
        /// which was 9.4 V low on a 69.4 V pack: the owner's handheld BMS tester
        /// and this formula agreed on all 23 cells within 0.01 V, and the sum
        /// within 0.02 V (protocol-notes/2026-10-20_cell_scale_wrong.md).
        /// Raw 0 (no reading) stays 0.
        var cellsVolts: [Double] { cellsRaw.map { $0 > 0 ? 2.0 + Double($0) / 128.0 : 0 } }

        /// The original's bar scale still works on raw / 50 (its 2-4 V ladder
        /// and 0-130 % legend were drawn for it), so the waterfall and the
        /// stored minute rows keep that scale and stay comparable.
        var legacyCellsVolts: [Double] { cellsRaw.map { Double($0) / 50.0 } }

        /// Pack voltage, as the sum of the cells.
        ///
        /// More trustworthy than R1 field2, which only carries a real number
        /// while the charger is engaged.
        var packVoltage: Double { cellsVolts.reduce(0, +) }

        /// Cell charge as a percentage on the original's own scale: 2.0 V is
        /// 0 %, 3.5 V is 100 %, and 3.95 V is 130 %.
        ///
        /// Read off the vendor's own bar markings — the `<=100%` mark sits on
        /// the `=3,5V` line, and the top of the 130 % legend lands on the
        /// `=4V` mark. This is the scale the waterfall colours use.
        var cellPercents: [Double] { legacyCellsVolts.map { VendorRamp.percent(forCellVolts: $0) } }

        /// Pack temperatures in degrees Celsius.
        ///
        /// Derived rather than fitted. The pack's BMS reports temperature as a
        /// 12-bit value at 0.0625 °C per count, documented in
        /// martinbogo/pt-battery-diagnostics against this same battery family.
        /// Pukshofer's serial layer passes a halved value, so one raw unit is
        /// 0.125 °C.
        ///
        /// This is the one assumption left in the decode, and it is not
        /// settled. Idle raws of 168–185 give 21.0–23.1 °C and a 2.5 h
        /// discharge takes them to 25.8–27.8 °C, which is a pack at room
        /// temperature warming about 5 °C under load. But one observed moment
        /// had the original displaying 27 °C while our raw read about 188,
        /// which points at raw/7 instead — 3.5 °C away. One anchor cannot
        /// settle it. See `COVERAGE.md` §2. Raw values are shown alongside
        /// everywhere this appears.
        ///
        /// Corrected 2026-10-19 from the original's circuit: each sensor goes
        /// through a divider by the constant 6.27. At 12:09:57 on 2026-10-18
        /// that gives 24.2-26.8 °C beside the original's TS of 24.4 °C; the
        /// old raw / 8 gave 19-21 °C, 4-5 °C under TS, which never fitted.
        var tempsCelsius: [Double] { tempsRaw.map { Double($0) / 6.27 } }

        /// Fields 65-68: one valid flag per sensor (1 = valid), in wire order
        /// T2, T1, T4, T3. The original adds 10 to a sensor whose flag is 0.
        var tempSensorValid: [Bool] {
            [66, 65, 68, 67].map { i in i < rawFields.count && rawFields[i].trimmingCharacters(in: .whitespaces) != "0" }
        }

        /// TS in degrees, on the same scale and with the same caveat.
        ///
        /// Replaced 2026-10-19 by the original's own formula, traced in its
        /// circuit: fields 7 and 8 are one value, `(f7 x 255 + f8) / 17`
        /// ("Bit1 und 2", "durch 17", "Gesammt Temperatur"). It gives 24.4 °C
        /// at 12:09:57 on 2026-10-18, exactly the "24" the original showed;
        /// the old `f8 / 8` read 19.9 there.
        var systemTempCelsius: Double? {
            guard let lo = systemTempRaw else { return nil }
            let hi = rawFields.count > 7 ? Int(rawFields[7].trimmingCharacters(in: .whitespaces)) ?? 0 : 0
            return Double(hi * 255 + lo) / 17.0
        }

        /// All five traces the original's temperature diagram draws:
        /// T1–T4 then TS.
        var allTempsRaw: [Int] { tempsRaw + (systemTempRaw.map { [$0] } ?? []) }

        /// field14. The pack BMS's own charge level, 0-255.
        ///
        /// Found 2026-10-19: 254 when full, falling smoothly to 12-14 at a real
        /// 60 V on all three recorded discharges (2026-09-06, 10-18, 10-19)
        /// and rising again while charging. The original's code has the notes
        /// "durch 17" and "(Key-Striche)" right before its R2 handler, so this
        /// is what its key bars come from. It is the BMS's estimate, not a
        /// measurement: after a deep discharge it can be wrong.
        var bmsCharge: Int? {
            guard rawFields.count > 14, let v = Int(rawFields[14].trimmingCharacters(in: .whitespaces)),
                  (0...255).contains(v) else { return nil }
            return v
        }

        /// Key bars 0-8 as the original draws them in `Ladeanzeige (Key)`.
        ///
        /// Read out of the original's own circuit (`comp.mod`, v3.02):
        /// eight `Trigger` blocks feed the eight "Info-Key Anzeige" LEDs, with
        /// thresholds 12, 35, 70, 94, 128, 152, 187 and 210 on this byte. One
        /// bar for each threshold passed. Matches the original's staircase of
        /// 2026-10-18 step by step.
        static let keyThresholds = [12, 35, 70, 94, 128, 152, 187, 210]
        var keyBars: Int? {
            bmsCharge.map { v in Self.keyThresholds.filter { v > $0 }.count }
        }

        /// The original's "Zellen Differenz", on its own scale.
        ///
        /// From its macro `Delta001`: max minus min of the 23 raw cell values,
        /// times 0.0078125 (1/128, the BMS's 7.8 mV ADC step). The cell bytes
        /// are 20 mV a count, so this reads 2.56 times lower than the real
        /// spread: 8 counts show as 0.0625 V where the cells differ by 0.16 V
        /// (audit B8). Kept only so numbers match the original's screen.
        var vendorDifference: Double? {
            guard let lo = cellsRaw.min(), let hi = cellsRaw.max() else { return nil }
            return Double(hi - lo) * 0.0078125
        }

        /// Fields 1, 2, 4, 5, 10 and 11: zero in every normal frame.
        ///
        /// The original's circuit says "Alle müssen NULL sein, dann Status =
        /// grün" (all must be zero, then status is green) next to its Status
        /// LED. Across about 4,600 recorded frames (idle, 0.6 A and 2 A charge,
        /// discharge, three packs) these six were all zero, except the one
        /// frame of a dead pack at 13 V during reanimation (32, 0, 144, 0, 73,
        /// 73), which a Segway would refuse. Inferred, not yet wire-traced.
        static let faultFields = [1, 2, 4, 5, 10, 11]
        var bmsFaultValues: [Int] {
            Self.faultFields.compactMap { i in
                i < rawFields.count ? Int(rawFields[i].trimmingCharacters(in: .whitespaces)) : nil
            }
        }
        var bmsFault: Bool { bmsFaultValues.contains { $0 != 0 } }

        /// Status green: no BMS fault field set and every cell flag 1. The
        /// flag row alone never changed in any recording, so on its own it
        /// could never turn red (audit B14).
        var cellsHealthy: Bool { !bmsFault && cellFlags.allSatisfy { $0 == "1" } }

        /// Per-cell fault, in cell order.
        var cellFaults: [Bool] { cellFlags.map { $0 != "1" } }

        /// Max minus min cell voltage — the original's `Zellen Differenz`.
        var cellSpread: Double {
            guard let lo = cellsVolts.min(), let hi = cellsVolts.max() else { return 0 }
            return hi - lo
        }
    }

    // MARK: - SSS, 12 fields

    struct SSSReading {
        /// field1. Alternates 87 and 89 while the keepalive is always SSW89,
        /// so it is not a set-then-readback echo.
        let field1: String
        /// field3. The low byte of word 1, the pack voltage. It was once the
        /// heatsink candidate; the heatsink is words 2 and 3.
        let field3: Int?
        let rawFields: [String]

        /// Pack voltage from word 1, once a second.
        ///
        ///     word1 = 3.852 x V + 466.4
        ///
        /// Fitted on 2026-09-06 over 211 samples on one pack during a
        /// discharge, 65.7-79.1 V, R-squared 0.9993. Confirmed unchanged on
        /// 2026-10-17 on a second pack during a charge: 109 samples at
        /// 78-86 V, mean error -0.16 V against the cell sum, sd 0.26 V.
        ///
        /// Below the fit's range it still holds: 75 readings at 59.4-65.6 V on
        /// 2026-09-06 give a mean error of -0.06 V. Single readings can be up
        /// to 2.75 V off, so the cutoff still judges on the cell sum.
        ///
        /// Nil outside 40-100 V, which no 23-cell pack reaches, so a frame
        /// that means something else never shows as a voltage. The 2026-09-04
        /// capture reads word 1 = 0 throughout; that falls back too.
        var packVoltage: Double? {
            let w = words
            guard w.count >= 2 else { return nil }
            // Word 1 / 10, as the original displays it. The old fit
            // (w1 - 466.4) / 3.852 was made against the wrong cell sum.
            let v = Double(w[1]) / 10
            return (40...100).contains(v) ? v : nil
        }

        /// The load's heatsink temperature from word 2, an NTC on a divider.
        /// Fitted 2026-10-18 against the original's own "Temperatur der
        /// Stromsenke", nine points from 19 to 67 °C, RMS 0.5 °C:
        /// `1/T = 0.0031120 + ln(w2 / (900 - w2)) / 4107`, T in kelvin.
        /// Nil outside the fitted span with some margin.
        var heatsinkCelsius: Double? {
            let w = words
            guard w.count >= 3, (150...800).contains(w[2]) else { return nil }
            let x = Double(w[2])
            let c = 1 / (0.0031120 + log(x / (900 - x)) / 4107) - 273.15
            return (0...100).contains(c) ? c : nil
        }

        /// Word 5 is a checksum, not data. The original adds the frame's
        /// values and only takes the voltage "wenn Checksumme OK"; on this
        /// app's recordings `(w1 + w2 + w3 + w4 - w5)` is a multiple of 255 in
        /// 119,820 of 119,855 frames. The 35 that fail are the stray readings
        /// (up to 2.75 V off) seen before; they are now dropped.
        var checksumOK: Bool {
            let w = words
            guard w.count == 6 else { return false }
            return (w[1] + w[2] + w[3] + w[4] - w[5]) % 255 == 0
        }

        /// The frame read as six 16-bit values, MSB then LSB.
        var words: [Int] {
            let ints = rawFields.compactMap { Int($0) }
            guard ints.count >= 12 else { return [] }
            return stride(from: 0, to: 12, by: 2).map { ints[$0] * 256 + ints[$0 + 1] }
        }

        /// Whether the electronic load is running, as the load itself reports it.
        ///
        /// Word 4 is the load-state indicator. The author annotates his own
        /// diagram with the two values it takes — `78 = SS EIN` and
        /// `556 = SS AUS` — and both were reproduced at the bench on
        /// 2026-09-05 on the same pack minutes apart:
        ///
        ///     load off   word4 = 550     against the author's 556
        ///     load on    word4 =  82     against the author's 78
        ///
        /// Six counts out in both directions, in opposite directions, which is
        /// what an analogue reading around a nominal figure looks like. The two
        /// states are nearly seven times apart, so the threshold between them
        /// does not have to be delicate.
        ///
        /// Nil when the frame is short or the value falls in neither band —
        /// better to say nothing than to report a load state from a reading
        /// that means something else.
        var loadRunning: Bool? {
            let w = words
            guard w.count >= 5 else { return nil }
            switch w[4] {
            case ..<200: return true
            case 400...: return false
            default: return nil
            }
        }
    }

    // MARK: - Parsing

    static func parseR1(_ line: String?) -> R1Reading? {
        guard let fields = split(line, tag: "R1"), fields.count >= 14 else { return nil }
        return R1Reading(
            chargeMode: fields[0] == "1" ? "2A" : "0.6A",
            chargerEngaged: fields[1] == "1",
            sl02TempRaw: Int(fields[2]) ?? 0,
            slVoltageRaw: Int(fields[3]),
            reanimationActive: fields[8] == "1",
            reanimationMinutes: Int(fields[9]) ?? 0,
            reanimationPulses: Int(fields[10]),
            endOfChargeRamp: Int(fields[11]),
            ratedCapacityMah: Int(fields[13]),
            rawFields: fields
        )
    }

    static func parseR2(_ line: String?) -> R2Reading? {
        guard let fields = split(line, tag: "R2"), fields.count >= 65 else { return nil }
        return R2Reading(
            systemTempRaw: Int(fields[8]),
            cellsRaw: fields[15..<38].compactMap { Int($0) },
            cellFlags: Array(fields[38..<61]),
            // T1-T4 in sensor order. The wire order is T2, T1, T4, T3
            // (fields 61-64), traced in the original's circuit, where they
            // are labelled links mitte, links aussen, rechts aussen, rechts
            // mitte.
            tempsRaw: [62, 61, 64, 63].compactMap { Int(fields[$0].trimmingCharacters(in: .whitespaces)) },
            rawFields: fields
        )
    }

    static func parseSSS(_ line: String?) -> SSSReading? {
        guard let fields = split(line, tag: "SSS"), fields.count >= 12 else { return nil }
        let r = SSSReading(field1: fields[1], field3: Int(fields[3]), rawFields: fields)
        // Drop frames that fail the checksum; the last good one stays.
        return r.checksumOK ? r : nil
    }

    /// Splits `field;field;...;=TAG` into its fields, or nil if the frame is
    /// not the one asked for.
    private static func split(_ line: String?, tag: String) -> [String]? {
        guard let line, line.contains("=\(tag)") else { return nil }
        return line.components(separatedBy: ";=\(tag)")[0].components(separatedBy: ";")
    }
}
