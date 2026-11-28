# SL02 / SS01 serial protocol — reference

Everything known about the wire protocol, consolidated. Where a claim is not
certain it says so, and says what would settle it.

**Transport:** FTDI USB serial, 9600 8N1. Confirmed from the vendor's own
driver package, which ships FTDI drivers for a Delock-branded adapter —
including Mac OS X builds, so the hardware has always been Mac-capable at the
driver level. Modern macOS has FTDI support built in, so nothing needs
installing.

**Hardware note:** the vendor's current published system is **SL03 / SS01**.
Everything here was learned from an **SL02**. The load is the same and the
command set is identical across every published software build, but an SL03 has
never been tested against this and may not answer identically.
**Framing:** host sends `CMD\r`; device replies `field;field;...;=CMD\r`.
**Poll loop:** `R1` → `SSW89` → `SSS` once per second, `R2` every ~20 s.

## Current formulas (read this first)

The sections further down are the research log, in the order things were found.
Several early readings there were later corrected. **This table is the current state
(2026-10-21)**; where a later section disagrees, this table wins.

| Value | Formula | Settled by |
|---|---|---|
| Cell voltage, R2 fields 15–37 | **V = 2.0 + raw / 128** (7.8125 mV per step) | handheld BMS tester on the same pack, every cell within 0.01 V, 2026-10-20 |
| Pack voltage, SSS word 1 | **V = word1 / 10** | same tester (69.42 V vs 69.7 V); also the original's own display |
| Pack voltage seen by the SL02, R1[3] | **V = (raw + 25) / 100.4** | R1[3] = 10.04 × word1 − 25 over 13,000 frames |
| Pack temperatures T1–T4, R2 fields 61–64 | **°C = raw / 6.27**, wire order **T2, T1, T4, T3** | original's circuit (`comp.mod`) |
| Pack system temperature TS, R2 fields 7 + 8 | **°C = (f7 × 255 + f8) / 17** | original's circuit |
| Sensor valid flags, R2 fields 65–68 | 0 = sensor not valid | original's circuit |
| BMS charge, R2 field 14 | 0–255; key bars = how many of 12, 35, 70, 94, 128, 152, 187, 210 it passes | original's circuit |
| Status red | any of R2 fields 1, 2, 4, 5, 10, 11 ≠ 0, or frame check fields 0/3/9 out of 220–250 | original's circuit |
| SL02 temperature, R1[2] | °C = 1.7 × (1024 − raw) / 13 − 16 | original's circuit, 692 → 27.4 °C (original showed 27) |
| SS01 heatsink, SSS words 2, 3 | °C = 1.7 × (1024 − w) / 14.56 − 17.6 | original's circuit |
| SSS checksum, word 5 | (w1 + w2 + w3 + w4 − w5) mod 255 = 0 | our data |
| Discharge current | 2 A, set by the SS01, **never measured** by either program | SS01 manual |
| "Balance 68" | the original's 68 = a real 68 V | follows from word1 / 10 |
| "Differenz" | (max − min raw) / 128 = the cell spread | original's Delta001 macro |

R2 has **75 fields** (replay recordings of the original keep only 72). There are
**16 commands** (the 15 below plus `KVG8600` / `KVG8000`, which writes the SL02's
V_Grenze calibration and is deliberately not used).

## The author's own annotations

`comp.mod` does not only carry the commands. It carries the author's working
notes, as `TText` labels dropped beside the blocks they describe — the German
comments of a man explaining his own diagram to himself. They settle several
things that were previously listed as unknown, and they contradict a couple of
things we had assumed.

| Offset | Note | What it settles |
|---|---|---|
| 7023–7229 | `SL-AUS` · `SL-Modus 0/1 (0,6A / 2A)` · `Spannungs Ausgabe / LADEN` | These sit inside the **`R3` receive branch**. `R3` returns the SL02's own status |
| 17044 | `Manuel Zellen Scan (R2)` | The manual cell scan **is an `R2` read**. There was never a separate command |
| 17147 | `SL-Version lesen` | The `SL-Version:` button reads, and it sits beside the `R3` parse |
| 29453 / 29505 | `Zellen lesen` · `alle Minuten Zellen lesen` | Cells are read **once a minute**, not every twenty seconds |
| 29082 / 29185 | `durch 17` · `Gesammt Temperatur` | A divide by **17** produces the overall temperature |
| 29288 | `(Key-Striche)` | The key-bar figure is computed here, next to that divide |
| 28147 / 28251 | `Alle müssen NULL` · `242` | A frame is validated against a header constant of **242**, which is exactly what `R2[0]` reads |
| 38554 | `Alle AD-Werte (Byte)` | Every measured value in these frames is a **byte** |
| 38128 / 38657 / 40055 | `Checksumme` · `wenn Checksumme` | The frames carry a **checksum**, and the original only evaluates data when it passes |
| 38760 | `Mittelwert` | Readings are **averaged** before use |
| 47110 | `Zählt, wie lange der Segway-Status rot ist` | Counts how long the pack has been status-red |
| 48030 | `Takt 3 Sek mal 100 = 300 Sekunden bis` | The stop happens after **300 seconds** of continuous red |
| 48240 | `mit 2 A rechnen` | Capacity is computed with 2 A, in the author's own words |
| 30990–31299 | `links aussen` · `links mitte` · `rechts mitte` · `rechts aussen` | T1–T4 in physical order, left outer to right outer |
| 58082 | `0°C Unterdrücken` | A sensor reading zero is suppressed rather than shown |
| 59077 | `Check der Daten von der Senke` | The load's data is validated before use |

## What eight builds say

Every published build was downloaded and read, not just the two on hand:
v2.16b, V2.18beta, V2.18beta_NL, V2.20, V2.22, V2.24, V2.25, V2.32, V3.01 and
v3.02_15beta, plus both SL-GUI builds for the charger alone.

**The command vocabulary is identical in all of them**, 2015 to 2018. There is
no later command, and there never was an earlier one that was dropped.

Two things only a comparison across versions could show:

**`R4` was added between V2.24beta and V2.32beta.** It appears in no build
before V2.32. The same release added a chart the author labels
`Chart für SL02 Temp. im System Fenster` and a reading called
`Temperatur des SL02`. Its receive branch extracts **twelve values**, feeds a
numeric display whose unit is `V`, and divides by **100**.

**The hardware disagrees.** Probed for the first time on 2026-09-05, `R4`
replied with **eight** fields, not twelve:

    R4  8000;670;680;60;580;1;63;0;=R4

Five of the eight are `R1` fields verbatim — `R1[13]` rated capacity, the
undecoded block `R1[4] [5] [6]`, and `R1[9]` — so `R4` and that block are one
problem rather than two. The receive branch reading twelve is still what the
author's diagram shows; either it over-allocates, or this SL02's firmware
(`V3.13`) answers a shorter frame than the build the branch was written for.
Not resolved. What is settled is that the twelve-value figure describes his
code, not this device's reply.

**`LE` really is "charging on".** In the charger-only SL-GUI there is no load
to interlock against, and its `Laden EIN` button sends `LE` directly — four
buttons, four constants, `LE` `LA` `M0` `M1`. The `STA`-then-delay-then-`LE`
sequence in SL-SS-GUI exists only because a load is present and must be stopped
first. That settles what `STA` is for: it is the interlock trigger, not the
charge command.

**The load reports its own state.** The author's notes changed between versions
in a way that gives it away. V2.24 says `unter 100 = SS EIN` — under 100 means
the load is on. V2.32 replaces it with two exact figures: **`78 = SS EIN`** and
**`556 = SS AUS`**. Our idle capture, taken with the load off, reads 552–553 on
the fourth `SSS` 16-bit value. That is the load-state indicator.

## How this was obtained

Not by reverse-engineering traffic alone. The vendor's software is a free
download from pukshofer.com, and inside `comp.mod` every command is stored as
a plain ASCII `$Const` — most of them adjacent to the vendor's own German
label, so they are effectively self-documenting. Captured serial traffic then
confirmed them independently.

Two mistakes of mine worth recording, because both came from the same habit:

- I first scanned `comp.mod` with a regex requiring an `SS`/`M`/`L`/`R`
  prefix. That **invented `M9`** (a false match) and **missed `STA`**
  entirely. Extracting every `$Const` without assuming the shape fixed both.
- I read R1 field3 as a used-capacity counter because it rose during a test,
  then as "present charge in mAh" because it sat near 7900 of 8000. Both
  wrong: it is the pack voltage as the charger measures it, ten times
  `SSS` word 1 (audit 2026-10-18).

## Commands — complete set

There are sixteen: the fifteen below plus `KVG8600` / `KVG8000` (writes the SL02's
V_Grenze calibration, found 2026-10-19, deliberately not used). There is nothing else in the file.

| Command | Vendor label | Meaning | Reply |
|---|---|---|---|
| `R1` | — | Main status, 14 fields | frame |
| `R2` | — | Cells and temperatures, 72 fields | frame |
| `R3` | — | **SL02 status and version.** Receive branch annotated `SL-AUS`, `SL-Modus 0/1 (0,6A / 2A)`, `Spannungs Ausgabe / LADEN` | `SL02  V3.13;953;` — 2 fields, observed 2026-09-05 |
| `R4` | — | Config/status echo. Five of its eight fields are `R1` fields verbatim | `8000;670;680;60;580;1;63;0;` — 8 fields, observed 2026-09-05 |
| `SSS` | — | Stromsenke status, 12 fields | frame |
| `SSW89` | "setze Watchdog der SS zurück" | Watchdog reset | none |
| `M0` | SL-Steuerung | Charge mode 0.6 A | `0;` |
| `M1` | SL-Steuerung | Charge mode 2 A | `1;` |
| `STA` | on the "Laden EIN" button | Part of the charging sequence | none |
| `LE` | — | Charging enable, follows `STA` after a delay | none |
| `LA` | Laden AUS | Charging off | none |
| `SSA33` | **"SS EIN"** | **Start discharge** | none |
| `SSA32` | **"SS AUS"** | **Stop discharge** | none |
| `MRE` | Reanimieren EIN | Reanimation start | none |
| `MRA` | Reanimieren AUS | Reanimation stop | none |

**Both answered on 2026-09-05**, the first time either had been seen replying.

`R3` returns two fields: `SL02  V3.13` — the firmware banner, which confirms
the SL-version reading the author's annotations implied — and `953`, undecoded.

`R4` returns **eight** fields, not the twelve its receive branch allocates.
Five of the eight are `R1` fields verbatim: `R1[13]` rated capacity, the
undecoded block `R1[4] [5] [6]`, and `R1[9]`. So `R4` and that block are a
single problem, and only `60` and `63` are new to `R4`. Neither reply is parsed
into fields yet — the app sends both and shows the raw text, because one
observation of each is not a decode.

### Charging is a sequence

`LE` is not on any button — it hangs off a delay chain (`TBTJump "Wart02"`
plus a monoflop). The "Laden EIN" button emits `STA`. Captured traffic:

    12:26:07.051  SSA32     stop the load first — interlock
    12:26:08.160  STA
    12:26:10.262  LE        ~2.1 s later

Sending `LE` on its own most likely does nothing.

### Cutoff voltage is not a command

In the original it is a slider (`TBTSlider`, "Einsteller analog (Schieber)").
The software watches the measured voltage and sends `SSA32` when the limit is
reached. Same approach here. Stop-on-status-red is likewise software, with a
hold time so a momentary red does not end a valid run.

## R1 — 14 fields

| Idx | Meaning | Confidence |
|---|---|---|
| 0 | Charge mode: 0 = 0.6 A, 1 = 2 A | confirmed by command + reply + state change |
| 1 | Charger engaged: 1 in every charge frame, 0 in every discharge, idle and reanimation frame (audit 2026-10-18) | confirmed |
| 2 | SL02 temperature, not charge voltage. Moves inversely to heat; 692 against the original's `SL02 Temp 27 °C`. Corrected 2026-09-06 | strong |
| 3 | **Pack voltage as the SL02 measures it**, `R1[3] = 10.04 x SSS word 1 - 25` over 13,000 frames on three packs: volts = `(R1[3] + 25) / 100.4` (corrected 2026-10-20; was `(R1[3] / 10 - 466.4) / 3.852`). Only while the SL02 is engaged (charge or reanimation); 0 otherwise and for a cycle or two after every `R2`. Read as "present charge in mAh" until 2026-10-18 — wrong, see `protocol-notes/2026-10-19_r2_wiring_traced.md` | confirmed |
| 8 | Reanimation active | confirmed |
| 9 | Minutes of the last reanimation: 1 … 7 a minute apart on 2026-10-18, kept after the run and across a pack replug | confirmed |
| 10 | Reanimation error-time limit ("Grenze ErrorZEIT" in the original's circuit; 21001 seen). Climbs only during reanimation | confirmed from circuit 2026-10-19 |
| 13 | V_Grenze calibration value (8000), echoed from `R4`; set by `KVG8600/8000`. Not a capacity. Read as "8000 mAh" until 2026-10-19 — wrong | confirmed from circuit 2026-10-19 |
| 4,5,6 | Calibration values 670, 680, 580, echoed from `R4` | confirmed from circuit 2026-10-19 |
| 7 | Charger PWM value ("PWM-Wert"): 49-53 while charging, 0 otherwise | confirmed from circuit 2026-10-19 |
| 11 | End-of-charge ramp. Climbs from 0 to 3000 in about 15 s once the pack is full; at 3000 the charge stops. An `R2` read resets it. Seen 2026-10-17, and on both 2 A charges of 2026-10-18. Read 672 for a few frames at the start of a 0.6 A charge. 22 Oct 2026: a charge started right after a test or a replug can open with the ramp at 200-800 and stall near 690 for minutes (seen 20, 21, 22 Oct); the app then reads R2 anyway (an R2 read resets the stalled ramp) | strong |
| 12 | Balancing ("Balanc" in the circuit): 1 while the pack balances at the end of a charge | confirmed from circuit 2026-10-19 |

## R2 — 75 fields

| Idx | Meaning | Confidence |
|---|---|---|
| 0, 3, 9 | Frame check values (242 / 241 / 227); must be 220–250 | confirmed from circuit |
| 1, 2, 4, 5, 10, 11 | BMS fault fields: any ≠ 0 turns the status red | confirmed from circuit |
| 7, 8 | **TS**, pack system temperature, **(f7 × 255 + f8) / 17** °C | confirmed from circuit 2026-10-19 |
| 14 | BMS charge 0–255; key bars = count of 12, 35, 70, 94, 128, 152, 187, 210 passed | confirmed from circuit 2026-10-19 |
| 15–37 | 23 cell voltages, **2.0 + raw / 128** volts | confirmed by a handheld BMS tester 2026-10-20 |
| 38–60 | 23 per-cell flags, 1 = ok | strong |
| 61–64 | pack temperatures, **raw / 6.27** °C, in wire order **T2, T1, T4, T3** | confirmed from circuit 2026-10-19 |
| 65–68 | sensor valid flags, 0 = not valid | confirmed from circuit |
| 69–71 | "UHC", meaning unknown | open |

**Cell scale (corrected 2026-10-20).** Until 20 Oct this file said raw / 50,
"confirmed three ways". All three checks compared the scale with itself or with a
range wide enough to fit it. An independent instrument settled it: the owner's
handheld BMS tester read a customer pack at 69.42 V with all 23 cells, and
`2.0 + raw / 128` reproduces every cell within 0.01 V (sum 69.44 V). raw / 50 read
59.98 V, 9.4 V low. 1 / 128 = 7.8125 mV is the constant in the original's own
Delta001 macro. See `protocol-notes/2026-10-20_cell_scale_wrong.md`.

**Five temperature traces, matching the vendor's report screen** (history; the
current scales are in the table above). T1–T4 are
the physical sensors at fields 61–64; TS, the pack system temperature, was first
read as field 8 alone (the circuit later showed fields 7 + 8). TS was found by correlating every undecoded field against the mean
of 61–64: it scores r = 0.906, with a range of 173–232 against the sensors'
168–222. Under the scale below it reads 21.8 °C rising to 27.3 °C across a
2.5 h discharge — the same band as the other four. Field 8 took no part in
deriving that scale, so its landing in range is independent corroboration.

**Temperature scale (superseded 2026-10-19: the original's circuit divides by
6.27, see the table above; the paragraph below is kept as history).** The BMS reports 12-bit values at 0.0625 °C per count
(documented in `martinbogo/pt-battery-diagnostics` against this same battery).
Pukshofer passes a halved value, giving 0.125 °C per raw unit. Idle raws of
168–185 → 21.0–23.1 °C; after a 2.5 h discharge, 206–222 → 25.8–27.8 °C. A
pack at room temperature warming ~5 °C under load. The halving is the single
assumption; ×1 would give 10.6 °C and ×4 would give 42 °C for an idle pack,
neither plausible.

## SSS — six 16-bit values, not twelve fields

**The byte-pair reading was rejected for the wrong reason, and it is right.**

It was tested as a counter theory and dismissed because "the values step
backwards in 15–30% of samples, which no counter does". That is true of a
counter. These are not counters. A voltage goes down as often as it goes up.

Two things put it back. First, the author's own arithmetic: immediately after
the `SSS` send block sits `TBTStrParts` → `TBTMul` → `TBTAdd` → `TBTDiv`, a
high-byte-times-constant-plus-low-byte combine feeding a divide, annotated
`80V = 800`. That is a 16-bit value scaled at ten counts per volt. Second, the
data pairs cleanly at even offsets, and every pair lands on a plausible number:

| Pair | Raw | ÷10 |
|---|---|---|
| (0,1) | 8279–8281 | — |
| (2,3) | 0 | — |
| (4,5) | 645–646 | **64.5 V** |
| (6,7) | 646–647 | **64.6 V** |
| (8,9) | 552–553 | **55.2 V** |
| (10,11) | 313–316 | **31.3 V** |

Each varies by a single count between frames — the signature of a stable ADC
reading, not of noise or of a counter. Four voltages, two of them within a
tenth of each other, on a page whose chart plots exactly two traces named
`Spannung SL` and `Spannung SS`.

What each one measures is not established. The capture behind this table was
taken with the load off, and none of the four equals the 82.5 V the cell sum
reports at the same moment, so they are not simply pack voltage. Reading them
with the load running is what settles it, and it matters: a working `SSS`
voltage would give a **once-a-second** pack voltage. Everything this app plots
today comes from `R2`, which is read once a minute, so its discharge curve is
a staircase where the original's is a curve.

Field 1's 87/89 alternation is explained by this too — it is the low byte of
the (0,1) pair, not a field in its own right.

Field 3 is the best candidate for the load's own heatsink temperature: binned
into 5-minute means it decreases monotonically across 48 consecutive buckets
over 2 h 20 m, moving *inversely* to the displayed temperature. Inverse is the
signature of an NTC thermistor, which is exponential rather than linear, so a
two-point fit would be wrong in between. Not implemented until there are
enough anchors to fit a curve.

## The discharge current

There is no current field in the protocol because there does not need to be.
The SS01 is a constant-current sink, and the manual states the discharge runs
at **2 A**. Confirmed four independent ways:

1. The SS01 manual states it outright.
2. A real completed test: ~2.5 h → 5.00 Ah.
3. The vendor's own reference curves, read at 1 Hz — `Referenzakku1` has
   9,499 readings = 2.64 h → 5.28 Ah against a stated 5.29 Ah.
4. A screenshot at 18.1 s elapsed showing 0,01 Ah — 2 A × 18 s = 0.010 Ah.

So capacity and energy are computed, not guessed:

    Ah = 2.0 × elapsed_hours
    Wh = Σ (pack_voltage × 2.0 × dt)

## Battery

LiFePO4, 4P23S, 92 cells, 73.6 V nominal, 3.2 V per cell. Long flat discharge
plateau then a sharp knee — normal for the chemistry, which is why capacity
is measured by coulomb counting rather than inferred from voltage.

## Hardware safety, independent of software

40 V under-voltage cutoff in hardware; the load stops after 15 s without a
watchdog reset; over-temperature shutoff; 4 A supply fuse. A crashed or buggy
application cannot over-discharge a pack. This is why the app sends `SSW89`
every cycle unconditionally, and why it does not stack confirmations on
ordinary controls.

## Two things that are deliberately absent from the wire

Both were searched for exhaustively across a 3-hour capture and came back
clean negative. Neither is a gap — they are simply computed by the software.

**The cutoff voltage is never transmitted.** No field in R1, R2 or SSS holds
66, 660, 6600 or 33 at any point, with the app's slider set to 66 V
throughout. This confirms what `comp.mod` shows: the setting lives in the GUI,
which stops the load itself when the measured voltage reaches it.

**The Ladeanzeige (Key) 0–8 indicator is not transmitted either.** No field
anywhere holds a value set within 0–8 that steps like a staircase. The fields
that do stay in that range are binary flags that flip too often. So the
original computes it, as the Segway's own key display does, from state of
charge — which is derivable here from charge level against rated capacity.

## Settled at the bench, 2026-09-05

- **`SSS` word 4 is the load-state indicator.** The author's own annotations
  give `78 = SS EIN` and `556 = SS AUS`; the frames read 82 with a 2 A load
  running and 550 with it off. The app reads the load state from this rather
  than from what it commanded.
- **`SSS` word 1 is the pack voltage.** *Corrected 2026-10-20: it is simply
  word1 / 10. The fit below was made against the cell sum on the old raw / 50
  scale and inherited its error.* Original note: at 3.852 counts per volt with a +466
  offset. `word1 = 3.852 x V + 466.4`, R² = 0.9993 over 211 samples across
  65.7-79.1 V. An earlier note here said it did *not* track the pack; that was
  two points judged against an assumed ten-counts-per-volt scale and it was
  wrong. **Confirmed on a second pack 2026-10-17**: 109 samples at 78-86 V
  during a charge, mean error -0.16 V, sd 0.26 V, with the fit unchanged. Ready
  to wire in. See `protocol-notes/2026-10-17_charge_second_pack.md`.
- **Pack temperature is `raw / 8`** *(superseded 2026-10-19: raw / 6.27)*. Checked against a measured 22 °C room:
  `/8` lands 0.5 °C low, `/7` 2.6 °C high, `/16` and the author's own
  `durch 17` about 10 °C.
- ~~**`R1[2]` is the charge voltage in 0.1 V.**~~ **Retracted 2026-09-06.** The
  check compared this app against itself. `R1[2]` is SL02 temperature; see
  the R1 table.

## Settled at the bench, 2026-10-17

A full 2 A charge on a second pack. Working in
`protocol-notes/2026-10-17_charge_second_pack.md`.

- **`SSS` word 1 holds on a second pack** (fit later corrected to word1 / 10), unchanged fit, mean error -0.16 V.
  It is not always populated: all 80 `SSS` frames in the 2026-09-04 capture
  read word 1 = 0 at 82.5 V. The app uses it only inside 40-100 V.
- **`R1[11]` is the end-of-charge ramp**, 0 to 3000, and 3000 ends the charge.
- **An `R2` read briefly interrupts the charge.** `R1[3]` and `R1[7]` read 0,
  the pack voltage dips about 2.5 V, and the `R1[11]` ramp restarts. The
  original reads `R2` once a minute; this app read it every 25 s then (now about every 20 cycles).

## Still open

- ~~`R3` and `R4` never observed~~ — **closed 2026-09-05**, both replied. What
  remains is decoding them: `R3` field 1 (`953`), and the `R4` / `R1[4] [5] [6]`
  block, which needs a read while charging and one while discharging to
  separate configuration from measurement.
- **The per-cell flag row.** `R2[38…60]` read `1` for all 23 cells in every
  one of 3,748 frames on record: healthy packs, C09 at 2.48 V under load, and
  a reanimated pack at 1.72 V a cell. It does not flag a weak or empty cell.
  The original stayed status-green on all of those too; what turns it red is
  not known.
- ~~The Stromsenke's own heatsink temperature.~~ **Closed 2026-10-18**: words
  2 and 3, `1/T = 0.0031120 + ln(w2 / (900 - w2)) / 4107`, RMS 0.5 °C over
  19-67 °C (`protocol-notes/2026-10-18_original_in_vm_discharge.md`). Older
  note: `SSS` **words 2 and 3** are the candidates as of 2026-09-05 — both fell about 35 % the moment a 2 A load
  started and they track each other to within half a count per volt. The older
  note below predates that measurement. SSS field 3 is the candidate and
  behaves like an NTC thermistor, so it needs several anchors to fit a curve.
  This measures the test rig, not the battery.
- ~~SSS word 5 (251-836, moves in every state).~~ **Closed 2026-10-19**: it is a
  checksum, `(w1 + w2 + w3 + w4 - w5) mod 255 = 0`. Word 0 is 8279-8281 except
  during a discharge, 8535-8537: bit 8 is a second load-on flag (audit
  2026-10-18). Words 1 to 4 are decoded (pack voltage, heatsink, heatsink,
  load state).
- ~~R2 field 14 anti-correlates with temperature.~~ **Closed 2026-10-19**: it is
  the BMS charge 0–255 that the key bars are drawn from.
- Still open (2026-10-21): the real discharge current (never measured, 2 A
  assumed by both programs). R2 fields 69–71 "UHC": always 0 on our packs
  (7,680 frames); most likely data only "uHiCap" (high-capacity) packs send, see
  `protocol-notes/2026-10-21_uhc_r3_and_first_pack.md`. R3 field 1: a measurement
  (953, then 970), meaning not settled; test plan in the same note.
