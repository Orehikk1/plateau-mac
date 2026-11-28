#import "style.typ": *

#cover(title: "Field Notes", sub: "How the SL02 / SS01 tester talks, and how to build your own app",
  kind: "Field guide 02", note: "Protocol · Formulas · Schematics")

#show: book.with(title: "Field notes", kind: "Field guide 02")

#text(size: 22pt, weight: "bold")[Contents]
#v(4mm)
#outline(title: none, depth: 1, indent: 0pt)
#v(1fr)
#text(font: "Menlo", size: 6.3pt, fill: mute)[Plateau 2.1 · Field guide 02 · October 2026. Research by the owner of DBC Customs with Claude (Anthropic). SL02/SS01 hardware and the original SL-SS GUI are by Pukshofer; this document is an independent description for repair and interoperability, not vendor documentation.]
#pagebreak()

= Read this first

This book is everything learned while rebuilding the Pukshofer SL-SS battery
tester software for the Mac (Sept–Oct 2026): the serial protocol, every field
of every reply, every formula, and how the original program's own circuit was
decoded to confirm them. It is written so that you can build your own app.

#tip("How sure is each fact?")[Every number here was checked at least two
ways: against recordings of the real hardware (about 120,000 frames, three
packs, every state) *and* against the original program's circuit or its
screen. Where something is still open, it says so in the last section.
Everything was learned on an SL02; the newer SL03 is untested.]

#warn[You are switching a 2 A load and a charger on a 75 V lithium pack. Keep
the hardware's own protections in place (SS01 40 V floor, 15 s watchdog,
fuse), never run two programs on one cable, and never leave a deeply
discharged pack unattended.]

= The system

#align(center, block(width: 100%, inset: 4pt)[
  #let bx(t, s, f: card) = box(fill: f, stroke: 0.6pt + ink, radius: 4pt, inset: 7pt, width: 30mm)[
    #text(weight: "bold", t) \ #text(font: "Menlo", size: 6.5pt, fill: mute, s)]
  #grid(columns: (auto, auto, auto, auto, auto), column-gutter: 4pt, align: horizon,
    bx("Mac", "Plateau app"),
    text(font: "Menlo", size: 7pt)[USB · 9600 8N1 →],
    bx("SL02", "charger · BMS link"),
    text(font: "Menlo", size: 7pt)[⇄],
    bx("Pack", "23 × LiFePO4 · BMS"))
  #v(3mm)
  #grid(columns: (auto, auto, auto), column-gutter: 4pt, align: horizon,
    h(42mm), text(font: "Menlo", size: 7pt)[same line ↓], bx("SS01", "2 A electronic load"))
])

One serial line reaches both units. Each command names its unit: `S…`
commands go to the SS01 load, the rest to the SL02 charger, which also reads
the pack's BMS (cells, temperatures, charge level, faults).

== Framing
The host sends `CMD\r`. The device answers `field;field;…;=CMD\r`: values
separated by `;`, ending with `=` and the command it answers. Match replies by
that tag, not by order.

== Poll loop
Once a second: `R1` (charger), `SSW89` (keeps the SS01's 15 s watchdog
happy), `SSS` (load). Every ~20 s, `R2` (the pack). Plateau reads `R2` every
cycle near the cutoff, where voltage falls fastest.

= Commands

The complete set: all 32 text constants in the original program were read,
and these are every command it can send.

#table(columns: (auto, auto, 1fr),
  [Command], [Unit], [What it does],
  [`M0` / `M1`], [SL02], [Charge mode 0.6 A / 2 A.],
  [`STA`], [SL02], [Charge start, step 1.],
  [`LE`], [SL02], [Charge on (sent about 2 s after `STA`).],
  [`LA`], [SL02], [Charge off.],
  [`MRE` / `MRA`], [SL02], [Reanimation start / stop (needs the vendor's red cable). The hardware ends it by itself.],
  [`R1`], [SL02], [Charger status, 14 fields.],
  [`R2`], [SL02], [Pack report, 75 fields (the BMS).],
  [`R3`], [SL02], [Firmware version text.],
  [`R4`], [SL02], [Calibration data, 8 fields.],
  [`KVG8600` / `KVG8000`], [SL02], [*Writes* the "V_Grenze" calibration. Do not use without knowing why.],
  [`SSA33` / `SSA32`], [SS01], [Load on / off.],
  [`SSS`], [SS01], [Load status, 12 bytes.],
  [`SSW89`], [SS01], [Watchdog keep-alive.],
)

== Sequences that matter
#table(columns: (auto, 1fr),
  [Action], [Send],
  [Charge on], [`SSA32` (load off first) → `STA` → ~2 s → `LE`],
  [Charge off], [`LA`],
  [Discharge start], [`LA` (charger off first) → ~2 s → `SSA33`],
  [Discharge stop], [`SSA32`],
  [Stop everything], [`SSA32`, `LA`],
  [Cell scan now], [`R2`],
)

= R1 · the charger

`R1` answers 14 fields. Example: `0;1;754;8008;670;680;580;52;0;7;21001;3000;0;8000`

#table(columns: (auto, 1fr, auto),
  [Field], [Meaning], [Scale],
  [0], [Charge mode: 0 = 0.6 A, 1 = 2 A], [—],
  [1], [Charger engaged (1 in every charge frame)], [—],
  [2], [SL02 temperature], [°C = 1.7 × (1024 − r) / 13 − 16],
  [3], [Pack voltage seen by the charger; 0 when not charging], [V = (r + 25) / 100.4],
  [4, 5, 6], [Calibration values (670, 680, 580), also in `R4`], [—],
  [7], [Charger PWM value (49–53 while charging)], [—],
  [8], [Reanimation active], [—],
  [9], [Minutes of the last reanimation (kept after)], [min],
  [10], [Reanimation error-time limit (21001)], [—],
  [11], [End of charge: 3000 = full], [—],
  [12], [Balancing], [—],
  [13], ["V_Grenze" calibration (8000 or 8600), not a capacity], [—],
)

= R2 · the pack

`R2` answers 75 fields from the pack's BMS. The original splits them in five
groups of 15.

#table(columns: (auto, 1fr, auto),
  [Field], [Meaning], [Scale],
  [0, 3, 9], [Frame check: always 242, 241, 227 (must be 220–250)], [—],
  [1, 2, 4, 5, 10, 11], [*Fault fields.* All zero on a good pack], [any ≠ 0 = red],
  [6, 12, 13], [Not used by the original], [—],
  [7, 8], [Pack system temperature TS], [°C = (f7 × 255 + f8) / 17],
  [14], [BMS charge level 0–255 (254 = full)], [key bars, below],
  [15–37], [Cells 1–23], [V = 2.0 + r / 128],
  [38–60], [Cell flags: 1 = ok, 0 = fault], [—],
  [61, 62, 63, 64], [Sensors *T2, T1, T4, T3* (in that order!)], [°C = r / 6.27],
  [65–68], [Sensor valid flags (same order)], [0 → +10 °C],
  [69, 70, 71], ["UHC-Byte 1/2/3" in the original, next to a "uHiCap Akku" switch. Always 0 on our LiFePO4 packs (7,680 frames): most likely data only high-capacity packs send], [—],
  [72–74], [Not used], [—],
)

== Key bars
The 8 bars of the Segway key: one bar for each threshold field 14 passes.

#table(columns: (auto, auto, auto, auto, auto, auto, auto, auto),
  [1], [2], [3], [4], [5], [6], [7], [8],
  [12], [35], [70], [94], [128], [152], [187], [210],
)

== Status
Status is *red* when any fault field is non-zero or a frame-check byte is out
of range, held for 5 minutes (100 × 3 s) before the original stops the load.
On a Segway such a pack shows a red charge light or causes a Safety Shutdown.

= SSS · the load

12 bytes, read as six 16-bit words (high byte × 256 + low byte).

#table(columns: (auto, 1fr, auto),
  [Word], [Meaning], [Scale],
  [0], [Status; +256 (bit 8) while the load runs], [—],
  [1], [Pack voltage, once a second], [V = w / 10],
  [2, 3], [Heatsink sensors], [°C ≈ 1.7 × (1024 − w) / 14.56 − 17.6],
  [4], [Current feedback: about 82 on, 550 off], [on / off only],
  [5], [Checksum], [see below],
)

== Checksum
`(w1 + w2 + w3 + w4 − w5) mod 255 = 0`. True in 119,820 of 119,855 recorded
frames; the 35 that fail are the stray voltage readings (up to 2.75 V off).
Drop them.

#tip("A correction, 20 Oct 2026")[Until 20 Oct these notes read the cells as
raw / 50 and the pack as (w − 466.4) / 3.852, and said the original's word 1 / 10
read high. A handheld BMS tester on the same pack (69.42 V, all 23 cells) proved
the opposite: cells are 2.0 + raw / 128 (every cell within 0.01 V) and word 1 / 10
is the real pack voltage. The original was right. Always check a scale against an
independent instrument, not against itself.]

= R3 and R4

- `R3` returns the SL02's firmware version as text, then a number that changes
  (953 on 5 Sep, 970 on 6 Sep): a measurement, not an ID. The original only shows
  it. To find out what it measures: send `R3` once with the charger off and once
  while charging.
- `R4` returns the SL02's calibration data, 8 fields, for example
  `8000;670;680;60;580;1;63;0`. The original only uses field 0 (shown / 100 as
  "V_Grenze"). Fields 0, 1, 2 and 4 are the same numbers `R1` repeats in fields
  13, 4, 5 and 6, which is why those never move.

= Formulas

```
pack V        = SSS word1 / 10                       (once a second)
cell V        = 2.0 + R2 raw / 128                   (23 cells, 7.8 mV steps)
charger V     = (R1[3] + 25) / 100.4
pack V (check)= sum of the 23 cells
Ah            = 2.0 A x hours of load                (no current is measured)
Wh            = sum(V x 2.0 A x dt)
% of new      = Ah / 5.2
range i2 km   = Ah x 38 / 5.2        x2: Ah x 18 / 5.2
spread        = max cell - min cell
"Differenz"   = (max raw - min raw) / 128            (= the spread)
cell vs median= cell V - median of the 23            (Cell behaviour)
TS °C         = (R2[7] x 255 + R2[8]) / 17
T1..T4 °C     = R2[62], R2[61], R2[64], R2[63]  / 6.27
SL02 °C       = 1.7 x (1024 - R1[2]) / 13 - 16
key bars      = count of R2[14] > 12,35,70,94,128,152,187,210
```

#warn[Neither the original nor this app measures the discharge current. Both
assume the SS01 draws exactly 2.00 A. Check it once with a DC clamp meter: if it
draws 1.95 A, every Ah figure is 2.5 % high.]

= Inside the original program

The Windows program is a *ProfiLab-Expert* project. Its whole logic lives in
one data file, `comp.mod`: a stream of blocks (adders, triggers, displays,
macros) with their positions, settings and the author's German notes, plus
2,818 wire segments.

== How it was read
+ *Parser.* Every block starts with its class name as a short string
  (`TBTTrigger`, `TBTFest`, `TSegment`…), then tagged values: `02` int8, `03`
  int16, `04` int32, `08`/`09` false/true. The head is: flag, x, y, inputs,
  outputs. Constants are 80-bit floats right after the caption.
+ *Sheets.* A macro's contents follow it inline and end at its last pin: a
  macro with n inputs and m outputs holds n + m pin blocks.
+ *Wires.* Segments are joined into nets, including T-junctions. Input k of a
  block sits at (x − 40, y + 40 (k + 1)).
+ *Pictures.* Any area can be drawn as a schematic and read like a drawing.

The tools are in the repository: `profilab_tokens.py`, `profilab_nets.py`,
`profilab_render.py`, `comp_mod_dump.py`.

#pagebreak(weak: true)
== Signal flows, redrawn

Each line below is our own drawing of one path through the original program.

#text(size: 8pt, fill: mute)[Battery reply]
#flow(("R2", "75 fields"), ("splitter", "5 × 15"), ("string → number", "one per field"), ("logic", "below"))
#text(size: 8pt, fill: mute)[Status]
#flow(("fields 1,2,4,5,10,11", "fault"), ("+ frame checks", "0, 3, 9 in 220–250"), ("sum ≥ 1 ?", "trigger"), ("STATUS RED", "held 5 min"))
#text(size: 8pt, fill: mute)[Key bars]
#flow(("field 14", "BMS 0–255"), ("only if status OK", "relay"), ("8 thresholds", "12 … 210"), ("KEY BARS", "0–8"))
#text(size: 8pt, fill: mute)[Pack temperature]
#flow(("field 7 × 255", ""), ("+ field 8", ""), ("÷ 17", ""), ("TS °C", ""))
#flow(("fields 61–64", "T2, T1, T4, T3"), ("÷ 6.27", ""), ("+ 10 if flag 0", "fields 65–68"), ("T1–T4 °C", ""))
#text(size: 8pt, fill: mute)[Load reply]
#flow(("SSS", "12 bytes"), ("pairs → 6 words", "hi × 256 + lo"), ("checksum OK ?", "w5"), ("word 1 ÷ 10", "averaged"), ("PACK V", "original scale"))
#text(size: 8pt, fill: mute)[Cutoff and Ah]
#flow(("pack V", ""), ("< cutoff slider ?", "only after start"), ("load off", "SSA32"))
#flow(("2 A", "assumed"), ("× time", ""), ("÷ 3600", ""), ("Ah", "integrated"))

#tip("Source")[Derived from analysis of the SL-SS GUI v3.02 (Pukshofer) and recordings
of the SL02 / SS01, for interoperability. No vendor code, files or screenshots
are included; the diagrams above are our own.]

= Build your own

A minimal reader in Python (needs `pyserial`). It only reads; add commands
only once you understand section 3.

#[
#show raw: set text(size: 6.3pt)
```python
import serial, time

port = serial.Serial("/dev/cu.usbserial-XXXX", 9600, timeout=1)

def ask(cmd):
    port.write((cmd + "\r").encode())
    line = port.read_until(b"\r").decode(errors="ignore").strip()
    if not line.endswith("=" + cmd):
        return None                      # not the reply we asked for
    return [int(x) for x in line.rsplit("=", 1)[0].strip(";").split(";")]

def words(b):
    return [b[i] * 256 + b[i + 1] for i in range(0, 12, 2)]

while True:
    ask("SSW89")                         # keep the SS01 watchdog happy
    s = ask("SSS")
    if s and len(s) == 12:
        w = words(s)
        if (w[1] + w[2] + w[3] + w[4] - w[5]) % 255 == 0:
            print("pack %.2f V  load %s" % (w[1] / 10,
                  "on" if w[4] < 200 else "off"))
    r2 = ask("R2")
    if r2 and len(r2) >= 72:
        cells = [2.0 + r / 128 for r in r2[15:38]]
        fault = any(r2[i] for i in (1, 2, 4, 5, 10, 11))
        bars = sum(r2[14] > t for t in (12, 35, 70, 94, 128, 152, 187, 210))
        print("cells %.2f-%.2f V  key %d/8  %s" % (min(cells), max(cells),
              bars, "STATUS RED" if fault else "ok"))
    time.sleep(1)
```
]

== Rules worth keeping
- One program per cable. A second one steals the port mid-test.
- Charger off before load on, load off before charger on, 2 s apart.
- Stop on the cell floor (any cell under 2.5 V under load), not only on the
  pack voltage.
- Judge the cutoff on two readings (word 1 *and* the cell sum); the pack falls
  fast at the end.
- Restarting the program during a charge stops the charger.

= Proof it works

#table(columns: (auto, auto, auto),
  [Test (2026-10-18/19)], [Original], [Plateau],
  [Same pack, 2 A test, 18 Oct (before the scale fix; cutoffs not identical)], [4.40 Ah · 309.2 Wh], [4.33 Ah · 308.9 Wh],
  [2 A charge after deep discharge], [2 h 15 min], [2 h 13 min],
  [Weak pack, 0.6 A charge then test], [—], [3.73 Ah · 258 Wh · 72 %],
  ["Differenz" at 12:09:57], [0.1953 V on screen], [0.1953 V from the formula],
  [TS at 12:09:57], ["24" on screen], [24.4 °C],
  [Key staircase], [8 steps on screen], [same 8 thresholds],
)

= How Plateau uses the data

#table(columns: (auto, 1fr),
  [Feature], [Rule],
  [Balance 68 cutoff], [The original's "68" is word 1 / 10 = a real 68 V. A run to 60 V real goes a little deeper; the passport shows the Ah at 68 V too.],
  [Time to full], [From the BMS level's rise over the last 20 min; before that, (100 − %) × 5.2 Ah / charge current + 15 min.],
  [Ah put in], [Charge-mode current × time (estimate; the charger tapers at the end).],
  [Pair the fleet], [Sort by Ah, pair neighbours. Pair range = weaker pack × 38 km / 5.2 Ah.],
  [Weak-cell mark], [More than 50 mV (about six 7.8 mV steps) under the median cell.],
  [Cell behaviour], [Every cell minus the median of the 23, averaged in 0.02 Ah steps from the test's CSV. *Left the others:* first Ah where a cell is 40 mV under and stays at least 20 mV under to the end; ranked #1, #2… *Stayed high:* 30 mV or more over at the end. Red at 100 mV under.],
  [Codes], [C-01/02/03 cell low, F-01 cell flag, S-01 spread ≥ 0.10 V, B-01 BMS fault, T-01/02 temperature.],
  [Live log], [`~/Documents/SL-SS Mac/live/telemetry.ndjson`, one line per cycle; over 20 MB it is moved to `archive/` and gzipped.],
  [Records], [One JSON (≈ 7 KB) and one CSV (≈ 380 KB) per test in `Library/`; charges in `Charges/`; reports in `Reports/`.],
)

= Still open

#table(columns: (auto, 1fr),
  [Item], [How to settle it],
  [Real discharge current], [DC clamp meter on one load lead during a test.],
  [Pack voltage vs a meter], [Settled 20 Oct with a handheld BMS tester (word 1 / 10 and 2.0 + raw / 128). A multimeter check at rest is still welcome.],
  [R2 fields 69–71 ("UHC")], [Always 0 on LiFePO4 packs; most likely bytes of the "uHiCap" (high-capacity) packs. One such pack on the bench would prove it.],
  [R3 second field], [A measurement (953, 970). Send R3 with the charger off and on.],
  [Cycle mode wiring], [Order known from the author's notes (charge, balance time, discharge, repeat); wires not traced.],
)

