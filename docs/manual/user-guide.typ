#import "style.typ": *

#cover(title: "Plateau", sub: "User guide", kind: "Field guide 01",
  note: "Charge · Test · Know your pack")

#show: book.with(title: "User guide", kind: "Field guide 01")

#text(size: 22pt, weight: "bold")[Contents]
#v(4mm)
#outline(title: none, depth: 1, indent: 0pt)
#v(1fr)
#text(font: "Menlo", size: 6.3pt, fill: mute)[Plateau 2.1 · Field guide 01 · October 2026. Built by the owner of DBC Customs with Claude (Anthropic). Hardware by Pukshofer; this guide is independent of the vendor.]
#pagebreak()

= What Plateau is

Plateau tests Segway PT battery packs (i2, x2) on a Mac. It drives the
Pukshofer *SL02* charger and *SS01* electronic load, charges a pack, empties it
at a steady 2 A, and tells you in plain words how much it still holds.

The name comes from the battery itself. A LiFePO4 pack holds an almost flat
voltage for most of a discharge: the *plateau*. A healthy pack stays on it for
a long time. A worn pack falls off early. Plateau measures how long.

#grid(columns: (1fr, 1fr, 1fr), column-gutter: 6pt,
  readout("3.73 Ah", "capacity"), readout("258 Wh", "energy"), readout("72 %", "of 5.2 Ah"))
#text(font: "Menlo", size: 7pt, fill: mute)[A real result: a weak pack, 19 Oct 2026.]

== What you need
#table(columns: (auto, 1fr),
  [Part], [Note],
  [SL02 charger], [Charges at 0.6 A or 2 A. Reports the pack's cells, temperatures and its own state.],
  [SS01 load], [Discharges at 2 A. Has its own 40 V floor, 15 s watchdog and fuse.],
  [USB serial cable], [9600 baud. Only one program can use it at a time.],
  [Mac], [macOS 13 or newer. Keep it plugged in for long tests.],
  [Pack], [Segway PT LiFePO4 (Valence), 92 cells: 4 in parallel × 23 in series, 73.6 V nominal, rated 5.2 Ah, made 2005–2018. The Li-ion *Extended Range* packs (2019 on) have other cell voltages and are not supported.],
)

#warn[Only one program may hold the cable. Quit the original Windows program (and any second copy of Plateau) before you start.]

= Install

+ Open *Plateau-2.1.dmg*.
+ Drag *Plateau* onto the *Applications* shortcut in the same window.
+ The first time, right-click Plateau in Applications and choose *Open*
  (the app is not notarized by Apple). After that it opens normally.

Your tests are kept in *Documents → SL-SS Mac*. Updating the app never touches them.

== Backup and a new Mac
The app does not carry your packs; the library does. Keep a copy:
- *File → Back Up Library…* saves one ZIP (tests, charges, reports, stickers)
  wherever you choose: iCloud Drive, a USB stick, the Desktop.
- *File → Restore Backup…* loads a ZIP on any Mac. Nothing is deleted; when a
  file exists on both sides, the newer one is kept.
- *File → Weekly Backup to iCloud Drive* (only when iCloud Drive is on) keeps the
  last five weekly ZIPs in *iCloud Drive → Plateau*. On a new Mac with no tests
  yet, Plateau finds the newest one and offers to restore it.

= First start

+ Connect the SL02 and SS01 to the Mac with the USB serial cable.
+ Open *Plateau*. The badge at the top right says *Connected* within a few seconds.
+ If it says *REPLAY* and the Bench shows *DEMO* with an orange "no pack
  connected" banner, no hardware was found: Plateau plays back a recorded
  session so you can look around. Nothing you press reaches a battery.
+ The welcome cards show at every start; tick "Don't show at next launch" to
  skip them. Help → Show Welcome Again brings them back.
+ Choose your language with the *EN* picker at the top right: English,
  Русский, Deutsch, Français, Español, Italiano, 中文.
+ Plug in a pack. The cells appear on the *Bench* within a minute.

== The top bar
One line across the top, left to right:
#table(columns: (auto, 1fr),
  [Part], [What it does],
  [Name screen], [A small dot-matrix display: *PLATEAU* lights up letter by letter, stays, fades, then a heartbeat line sweeps across. Hover it for the app's description.],
  [Rooms], [*Bench*, *Pack*, *Workshop*, *Lab*. Drag them to change the order.],
  [Link badge], [*Connected* (green, the dot pulses with every reply), *REPLAY* (no hardware, recorded demo) or *No device*.],
  [Motion switch], [Sparkles = full animation. Click for *minimal*: only live data moves (the link dot, the Workshop lamps, the live curve). Saves a little energy on long charges.],
  [EN], [The language: English, Русский, Deutsch, Français, Español, Italiano, 中文.],
)

#tip("Keep the Mac awake")[A test takes about 2 hours, a slow charge up to 8.
Plateau keeps the link alive, but the Mac must not sleep. Use a power adapter.]

= The Bench

Plateau has four rooms: *Bench* (charge, quick check, result), *Pack* (every
pack's passport and history), *Workshop* (the original program's detailed pages,
where the full test runs) and *Lab* (extra measurements in plain words). Drag
the room tabs to change their order.

The Bench is the one screen you need. It shows what the pack is doing in one
word, the number that matters in big type, and the 23 cells.

#fig(width: 82%, "assets/bench.png", [The Bench. Here without a pack connected, so it shows DEMO data.])

#table(columns: (auto, 1fr),
  [Part], [What it tells you],
  [State word], [IDLE, CHARGE, FULL, CHECK, TEST, DONE or STOP, in orange dots.],
  [Big number], [Pack volts at rest; Ah during and after a test.],
  [Sticker], [The verdict: "72 % · about 27 km", or "FULL · ready to test". During a test it says "SO FAR": what came out until now, not what is left.],
  [Segway ride], [During and after a test: a Segway rides along a road marked 0–40 km. Where it is = how far this pack would have taken you so far (Ah × 38 km ÷ 5.2 Ah). Flags mark a new pack (38 km) and this pack's last test. When the test ends, it stops where the pack ran out.],
  [Curve], [Pack volts, live: the last 10 minutes at rest, the whole run during a test. The orange dashed line is the cutoff.],
  [Cells], [All 23 cells. A cell more than 50 mV under the middle cell turns orange.],
  [Key], [What the Segway key would show: 8 bars from the pack's own BMS.],
  [Serial], [Type or scan the pack's serial. *Last pack* brings back the serial you used before a restart.],
  [Keys], [#key("CHARGE") #key("CHECK 2 MIN") #key("STOP"). Each asks once before it acts. The full test is on the Workshop's *Discharge* page.],
  [Check card], [After a 2-minute check: how much each cell dropped under load, in one plain sentence.],
  [Last result], [The pack's last test, and in one line which cell ran out first.],
  [Small "i"], [Click it for a short explanation of that reading.],
  [Watching], [Link, charge mode, cutoff switch (60 V real or Balance 68), cell floor, pack temperature.],
  [Today], [Tests finished today, and the pack on the bench if not tested yet.],
)

= Charging

+ Choose the current: *2 A* for normal packs, *0.6 A* for a weak or just-revived pack.
+ Press #key("CHARGE") and confirm.
+ The state word shows *CHARGE*, then *FULL* when the charger says it is done.

#table(columns: (auto, auto, 1fr),
  [Current], [Typical time], [When],
  [2 A], [about 2 h 15 min], [After a full test, healthy pack.],
  [0.6 A], [6 to 8 h], [Weak, deep-discharged or revived packs.],
)

While charging, the Bench shows a battery made of 23 columns of dots, one per
real cell, filling as each cell fills. A cell that lags behind shows red. A
yellow bolt glows and dots flow in, faster at 2 A. The *charge time* card shows
the time to 80 % and to full, how long it has charged and the Ah put in (an estimate).
When the charge ends, an orange banner says so and the charge is saved to the
pack's history.

A full pack reads about 86–87 V on the charger and settles near 80 V after ten
minutes off it. You can switch from 0.6 A to 2 A during a charge.

= Checking and testing a pack

== The 2-minute check
#key("CHECK 2 MIN") on the Bench puts the 2 A load on the pack for two minutes and
shows how much each cell drops. Healthy cells drop about the same. A cell that
drops clearly more than the others is weaker, or has a bad connection. The check
is quick, so you know at once whether a pack needs a full test or a repair. It
does not measure capacity (Ah) or range, and it is not saved as a test; it is
listed on the pack's passport under *2-minute checks*.

== The full test
+ Charge the pack full, then let it rest about 10 minutes.
+ Type the serial number on the Bench.
+ Open *Workshop → Discharge* and press #key("START"). Plateau turns the charger
  off first, waits two seconds, then starts the 2 A load.
+ The test ends by itself at the cutoff, and the run is saved. The Bench shows
  the result.

#fig(width: 82%, "assets/discharge-live.png", [The detailed Discharge page: curve against two
reference packs, minute-by-minute waterfall, cells, totals and load settings.])

== The cutoff
Plateau stops at a *real 60 V* by default, the manual's standard. Switch the
cutoff to *Balance 68* to stop at a real 68 V, like the original program's old
results ("68" on its scale is a real 68 V). The pack's voltage falls fast at the
end, so little charge lives between the two, and every passport shows both.
Plateau remembers your choice, also after a restart.

== Safety stops
#table(columns: (auto, 1fr),
  [Stop], [When],
  [Cutoff], [Pack reaches the cutoff voltage.],
  [Cell floor], [Any cell drops under 2.5 V under load.],
  [Status red], [The pack's own BMS reports a fault for 5 minutes.],
  [SS01], [Its own 40 V floor, 15 s watchdog, over-temperature cutoff and fuse.],
)

#tip("Why a run might not be saved")[Plateau only records a run that starts
above 76 V, so half-charged packs are not stored as weak ones. Untick
"Record only above 76 V" on purpose if you want to test anyway.]

= Reading the result

#table(columns: (auto, 1fr),
  [Number], [Meaning],
  [Ah], [What the pack gave: 2 A × time to the cutoff. Compare with 5.2 Ah.],
  [Wh], [Energy: volts × 2 A over the run.],
  [%], [Ah against the 5.2 Ah of a new pack.],
  [km], [Rough range: 38 km per 5.2 Ah on an i2, 18 km on an x2. A best case; hills, cold and load cut it.],
  [Band], [A ≥ 90 %, B 75–90 %, C 60–75 %, D < 60 % of a new pack. A label for the number, not a verdict.],
  [Weakest cell], [The lowest cell at the end of the test, and its voltage.],
  [Ran out first], [The cell that left the others first (see *Which cell ran out first* below).],
  [Spread], [Highest minus lowest cell. Under 0.1 V at the end is a well-balanced pack.],
)

== Which cell ran out first
A pack is 23 cells in a row. The Segway stops when the *first* of them is
empty, so the weakest cell decides how far it goes. Plateau compares every cell
with the middle cell (the *median*) at the same moment, over the whole test.
The pack's own voltage drop cancels out, so even a 40 mV difference shows.

#table(columns: (auto, 1fr),
  [Colour], [In plain words],
  [Red / orange], [Ran out early: the weakest cells. *#1* is the cell that left the others first.],
  [Blue], [Stayed fuller than the others at the end. The cell holds more than the rest, or got more charge than the rest (the pack is not balanced).],
  [Grey], [Normal: did the same as most cells.],
)

You find it in three places: the *Cell behaviour* card on the passport (one line
per cell over the test, the end value of every cell, and whether the same cell
ran out first in earlier tests), section 02 of the PDF report, and the
*Timelapse*, where a line moves through the test and the bars show each cell
against the median at that moment. The words state what the cells did, never
what to repair.

#fig(width: 82%, "assets/cell-behaviour.png", [Cell behaviour on a pack's passport: C08 left the others
first at 2.14 Ah; C13, C18 and C21 stayed higher than the rest.])

== Plateau health
Plateau can show how many Ah the pack gave for every volt it dropped. The two
peaks are the plateau. A worn pack has lower, smaller peaks; the same pack
tested months apart shows its ageing.

#fig(width: 82%, "assets/plateau-health.png", [White: a good pack, two tall peaks. Orange: a
weak pack, the upper peak half gone and 2 V lower.])

== Key bars
The 8 bars are the pack's own fuel gauge (the BMS), the same one the Segway key
shows. They are the battery's estimate, not a measurement: after a deep
discharge they can be wrong. Plateau's Ah comes from the test itself: 2 A × the time the pack held up.

= Alerts to your iPhone

Plateau can ring your iPhone and Watch when something happens, with no extra
app: it puts a reminder in an iCloud list called *Plateau*.

+ On the Bench, turn on *Via iCloud Reminders* and allow access when macOS asks.
+ Press *Send test alert*. Your iPhone rings within about a minute.

You are told when a run finishes and is saved, when a run is *not* saved,
on a safety stop, when a charge is full, and if the cable is lost.

= The Pack room

#fig(width: 82%, "assets/pack.png", [The Pack room: fleet strip, pack list and one pack's passport.])

- *Fleet strip:* number of packs, median Ah, how many in each band, packs last
  tested over a year ago, and *Pair the fleet*.
- *Pack list:* sort by *Ah*, *Date* or *Label*. Tap the chosen sort again to
  reverse it (newest or oldest first, most or least Ah).
- *Passport:* serial, owner, label year, the result, and a line comparing a new
  pack with this one (Ah, km and the % drop). The dots behind it light up to the
  pack's share of a new pack's capacity, in its band colour.
- *Findings:* the last test in plain measurements. A headline (for example
  "All 23 cells stayed together to the end", or which cells ended below the
  others), the 23 cells as they ended the test (green with the others, orange
  40+ mV under the median, red 100+ mV under, blue 30+ mV over), and the same
  numbered observations the PDF prints. It states what was measured, never what to do.
- *Cell behaviour:* which cell ran out first, in plain words and as a chart
  (see *Reading the result*).
- *Sticker:* the 20 × 10 mm Niimbot label with a QR code, saved as PNG. The
  203 dpi file is pure black and white with bold text, so Wh and the cutoff stay
  readable on a thermal print.
- *PDF report:* one page in Plateau's style, for sending to a repairer: result,
  conditions, chart, observations and history.
- *Pack details:* the owner (empty for your own packs) and the year the cells
  were replaced. The label year is the case, not the cells.
- *History and charges:* every test and charge of the pack, with a *Timelapse*
  that plays the test back: the curve, each cell against the median, and the
  readings at every moment. Drag on either chart to jump to any moment.
- *2-minute checks:* every quick check of this pack.
- *Runs without a serial:* give them the serial so they join the pack's history.

== Pair the fleet
A Segway runs as far as its weaker pack. *Pair the fleet* sorts all packs by Ah,
pairs neighbours, and shows each pair's estimated km and the km the stronger
pack cannot give in that pair.

== Observation codes
The Cells page lists what one reading shows, as short codes. They state
measurements only.

#table(columns: (auto, 1fr),
  [Code], [Means],
  [C-01], [A cell more than 50 mV under the middle cell.],
  [C-02 / C-03], [A cell under 2.8 V / under the 2.5 V floor.],
  [F-01], [The BMS cell flag reports a fault for one cell.],
  [S-01], [Spread of 0.10 V or more between the highest and lowest cell.],
  [B-01], [The BMS fault fields are not zero (status red).],
  [T-01 / T-02], [A sensor at 45 °C or more / sensors more than 8 °C apart.],
)

= The Lab

The Lab shows extra measurements in plain words, for the pack whose serial is on
the Bench (or one you choose). A short guide at the top says how to use it
(*Hide* folds it away; *How to use LAB* brings it back), and every card starts
with one orange line: when it is useful.
- *Cells · which cell is weak?* How much each cell dropped in the 2-minute
  check, and the cell that ran out first in every full test. Use it when a
  Segway stops early.
- *Pack · can you trust the key?* The Segway key's bars against the real
  capacity: on an old pack the bars run out sooner than they should.
- *Fleet · all packs:* packs that go well together in one Segway, and packs
  with a problem, per owner.
- *Log · what happened:* every command, every stop and its reason (button,
  cutoff, safety), charger and load on or off, pack plugged in or unplugged,
  and every charge and test saved, newest first. Use it when something stopped
  and you want to know why. *Open log folder* shows the raw files.

= The Workshop

The Workshop holds the original program's pages, in Plateau's style. The full
test runs on its *Discharge* page: every reading the original showed, the
cutoff, the key level and the lamps. The Bench shows the result when it ends.

== Reanimation
A pack that was discharged too deeply switches itself off. With the vendor's
red cable connected, the *Control* page can wake it: #key("START") sends the
wake-up and asks once, #key("STOP") ends it, and *Stop everything* ends it too.
The charger ends a reanimation by itself after a short time. Stay with the pack
the whole time, then charge it at 0.6 A.

== Discharge page
Three graphs stacked on one timeline: the *pack curve* on top, *each cell
against the median* in the middle, and the minute-by-minute table at the
bottom. The curve and the cell graph are exactly the same width, so a moment on
the curve sits straight above the same moment in the cells. When a cell leaves
the others (40 mV under the middle cell, and still under), a dashed line marks
that moment on both graphs, the curve gets a dot such as "C08 · 71.1 V", and the
cell graph says at which pack voltage and Ah it happened. You see it live, while
the test runs.
- *Stop on status red (Abschalten bei Status rot):* when ticked, the test ends
  by itself if the pack's own electronics report a fault for more than a
  moment. Leave it on.
- *Record only above 76 V (Rec ab 76V):* a run only counts if the pack started full.
- *Key level (Ladestand):* the eight bars the Segway key would show, from the
  pack's own estimate. It is updated about every 20 s.
- *Data query (Daten Abfrage):* two green lamps. *Send* flashes when a
  command goes out, *Receive* flashes when the reply comes back. If Send flashes and Receive stays dark, the cable or the charger is not
  answering.
- *Battery:* the pack drawn flat: 23 cells in two rows, and the four
  temperature sensors. A cell glows orange when it is more than 50 mV under the
  middle cell, and red when it is under 2.5 V or flagged by the pack. Hover a cell for its
  voltage; the line underneath names any odd cell.

= Menu bar and help

== Menu bar
The Mac's top bar shows the pack at a glance: *TEST 1.23 Ah*, *CHG 82.1 V*,
*FULL*, *STOP* or the pack voltage. Click it for the details and a
#key("Stop everything") key. You can close the window during a test; the link
keeps running.

== Help
The Help menu opens this guide and the Field Notes, and shows the welcome
cards again.

= When something is wrong

#table(columns: (auto, 1fr),
  [You see], [Do this],
  [DEMO / REPLAY], [No pack connected. Check the cable. Quit the original program and any second Plateau.],
  [Charge will not start], [Unplug the charger, reseat the pack, try again.],
  [Status red], [The BMS reports a fault (code B-01). On a Segway this pack would show a red light.],
  [Cells very low, nothing charges], [The pack is asleep from a deep discharge. Wake it with the vendor's red cable: *Workshop → Control → Reanimation*.],
  [Run not saved], [It started under 76 V. Charge fully first.],
)

#warn[Never leave a reanimating or deeply discharged pack unattended. Charge
revived packs at 0.6 A.]

= Words

#table(columns: (auto, 1fr),
  [Word], [Meaning],
  [Plateau], [The long, flat middle of a LiFePO4 discharge.],
  [Cutoff], [The voltage where a test stops.],
  [Balance 68], [The original program's standard cutoff: "68" on its scale, a real 68 V.],
  [Rev], [The pack's BMS software revision on the label (AB, AC, AF … AJ). Later letters are newer.],
  [Median], [The middle value: of 23 cells, the 12th from the bottom. Plateau compares every cell with it.],
  [BMS], [The battery's own electronics: cells, temperatures, charge level, faults.],
  [Spread], [Highest minus lowest cell voltage.],
  [Reanimation], [Waking a pack that switched itself off after a deep discharge.],
  [SL02], [The Pukshofer charger. Also reads the pack's BMS.],
  [SS01], [The Pukshofer electronic load: a steady 2 A.],
  [LiFePO4], [The cell chemistry of Segway PT Li-ion packs: 3.2 V per cell, 23 in series.],
  [Ah], [Amp-hours: how much charge the pack delivered.],
  [Wh], [Watt-hours: how much energy it delivered.],
  [Cell floor], [2.5 V. No cell may go lower under load; the test stops.],
  [Key bars], [The 8 bars of the Segway key: the BMS's own charge estimate.],
  [Record gate], [76 V. A test must start above it to be saved.],
  [Status red], [The BMS reports a fault. A Segway would refuse the pack.],
)

== Quick card
#grid(columns: (1fr, 1fr), column-gutter: 8pt, row-gutter: 6pt,
  tip("Charge")[#key("2 A") normal · #key("0.6 A") weak · full at #key("FULL")],
  tip("Rest")[10 minutes off the charger before a test.],
  tip("Check")[Serial in, #key("CHECK 2 MIN"): which cell is weak, in 2 minutes.],
  tip("Test")[Workshop → Discharge → #key("START"), about 2 hours.],
  tip("Judge")[Ah against 5.2. Which cell ran out first. Spread under 0.1 V.],
  tip("Revived")[0.6 A, never unattended.],
)

