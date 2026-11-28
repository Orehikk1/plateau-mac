<p align="center">
  <img src="docs/screens/icon.png" width="128" alt="Plateau icon">
</p>

<h1 align="center">Plateau</h1>

<p align="center">
  Segway PT i2 / x2 battery tester for macOS<br>
  for the Pukshofer <b>SL02</b> charger and <b>SS01</b> electronic load
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-13%2B-141516?style=flat-square">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-FF5F1F?style=flat-square">
  <img src="https://img.shields.io/badge/license-MIT-141516?style=flat-square">
</p>

Plateau charges a pack, empties it at a steady 2 A and tells you, in plain
numbers, how much it still holds. The name comes from the long, flat voltage
*plateau* of LiFePO4 cells: a healthy pack stays on it a long time, a worn one
falls off early.

![The Bench](docs/screens/bench.jpg)

## Features

| | |
|---|---|
| **Bench** | Charge, 2-minute cell check, result. Live voltage curve, 23 cells, Segway key gauge, a dot-matrix charging battery (one column per real cell) with time to 80 % and to full. During a test a Segway rides along a 0–40 km road: where it stops is how far the pack would go. |
| **Which cell ran out first** | Every cell against the median of the 23 over the whole test: which cell left the others first (and at how many Ah), which stayed high, the end value of each cell, and whether the same cell was weak in earlier tests. In plain words, in the app, the PDF and the timelapse. |
| **Safety** | Cutoff at a real 60 V or *Balance 68* (a real 68 V), 2.5 V cell floor, BMS fault (status red), cable-loss watch. |
| **Pack room** | A passport per pack: capacity band A–D, new-vs-this comparison, history of tests and charges, owner, cell age. |
| **Fleet pairing** | Pairs all packs by capacity: a Segway runs as far as its weaker pack. |
| **PDF report** | One page per pack, ready to send to a repairer. Measurements only. |
| **Sticker** | 20 × 10 mm Niimbot label with QR code. |
| **Alerts** | iPhone and Apple Watch ring through iCloud Reminders when a test ends or stops. |
| **Menu bar** | Pack state at a glance; the window can be closed during a test. |
| **Timelapse** | Play any saved test back: the curve, each cell against the median, the readings at every moment. |
| **Lab** | Extra measurements in plain words: which cell drops most under load, whether the Segway key's bars can be trusted, packs that pair well, packs with a problem, and a log of every command, stop (with its reason), charge and test. |
| **Light on the Mac** | Animations run on Core Animation from pre-rendered pictures: about 6–7 % CPU while charging or testing. A switch next to the language picker turns them down to the minimum (only live data moves). |
| **Languages** | English, Русский, Deutsch, Français, Español, Italiano, 中文 (also the PDF report). |
| **Workshop** | The original program's detailed pages: the full test, reanimation with the vendor's red cable, every reading. During a test the pack curve and each cell against the median sit on one timeline, so you see live at which pack voltage a cell starts to drop. |

## Screens

![Which cell ran out first](docs/screens/cell-behaviour.jpg)

| Pack room | Timelapse |
|---|---|
| ![Pack room](docs/screens/pack.jpg) | ![Timelapse](docs/screens/timelapse.jpg) |

| Lab | Workshop · Discharge |
|---|---|
| ![Lab](docs/screens/lab.jpg) | ![Discharge](docs/screens/discharge.jpg) |

| PDF report | Sticker |
|---|---|
| <img src="docs/screens/report-sample.jpg" width="380"> | <img src="docs/screens/sticker.png" width="380"> |

## Documentation

- **[User guide](docs/manual/Plateau-User-Guide.pdf)**: how to charge, test and read a pack.
- **[Field notes](docs/manual/Plateau-Field-Notes.pdf)**: the SL02 / SS01 serial protocol, every field and formula, and how it was decoded. Includes a small Python reader for building your own tools.
- [PROTOCOL.md](PROTOCOL.md): the raw research. Its first table holds the current formulas.

## Download

1. Get **Plateau-2.1.dmg** from the [Plateau website](https://plateau-iota-two.vercel.app/).
2. Open it and drag **Plateau** onto **Applications**.
3. First launch: right-click Plateau → **Open** (the app is not notarized by Apple).

## Build

```sh
cd mac-app && ./build_app.sh
open build.noindex/Plateau.app
scripts/make_dmg.sh        # Plateau-2.1.dmg with the drag-to-Applications window
```

macOS 13+, Swift 5.9+. A build from this repository has no recorded demo session or
reference curves (those data files are not included), so without the tester connected
it shows no readings.

## Credits

Built by the owner of DBC Customs together with **Claude** (Anthropic) as a coworker:
protocol decoding, app code, design and documentation.
SL02 / SS01 hardware and the original SL-SS GUI are by Pukshofer (Austria). This
project is independent, made for repair and interoperability, and contains no
vendor code, files or screenshots.

> Measured values describe one bench test only. They are not a guarantee of range,
> life or safety, and not a repair instruction.

## License

[MIT](LICENSE). Provided as is, without warranty.
