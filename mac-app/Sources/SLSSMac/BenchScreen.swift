import SwiftUI

/// Plateau 2.0: the Bench room.
///
/// One screen for the whole job at the bench: what the pack is doing in one
/// word, the one number that matters in big type, the 23 cells, three keys.
/// Built next to the original's pages, not instead of them, until the owner
/// has used it on real runs (archive/REDESIGN.md, sections 3 and 10).
///
/// Every value shown comes from the same `DeviceController` and `TestSession`
/// the other pages read. Nothing here is estimated that the other pages do
/// not already estimate.
struct BenchScreen: View {
    @ObservedObject var device: DeviceController
    @ObservedObject var session: TestSession
    @ObservedObject private var quick = QuickCheck.shared
    @AppStorage("lastSerial") private var lastSerial = ""
    @AppStorage(Motion.key) private var motion = "full"
    @ObservedObject var alerts: PhoneAlerts
    @ObservedObject var charge: ChargeTracker
    @StateObject private var trace = LiveTrace()

    var body: some View {
        HStack(alignment: .top, spacing: P.gap) {
            VStack(spacing: P.gap) {
                display
                cellStrip
                quickCard
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The side cards scroll on their own when the window is short
            // (13"/16" screens), so the display and cells never get cut.
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: P.gap) {
                    serialCard
                    keys
                    keyCard
                chargeTimeCard
                    watchingCard
                    alertsCard
                    lastRunCard
                    sessionCard
                }
            }
            .frame(width: 300)
        }
        .padding(P.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(P.body)
        // Unplugging switches to REPLAY data: start a fresh trace so the two
        // sources are never joined into one line.
        .onReceive(device.$isSimulated) { sim in trace.reset(); trace.seed(simulated: sim) }
        .onReceive(device.$sssCycle) { _ in
            if let v = device.packVoltage { trace.add(v) }
        }
    }

    // MARK: State

    enum BenchState: String {
        case idle = "IDLE", charge = "CHARGE", full = "FULL", test = "TEST", check = "CHECK", done = "DONE", stop = "STOP"
    }

    private var state: BenchState {
        if quick.running { return .check }
        if device.isDischarging { return .test }
        if let r1 = device.r1, r1.chargerEngaged {
            return (r1.endOfChargeRamp ?? 0) >= 3000 ? .full : .charge
        }
        if device.stopReason != nil, session.archived == nil { return .stop }
        if session.archived != nil { return .done }
        return .idle
    }

    /// Replay shown as DEMO (grey word, grey number, yellow banner), except
    /// with the dev flag `-showcase 1`, used only to record clips for the
    /// web page from replay data.
    private var demoLook: Bool { device.isSimulated && !UserDefaults.standard.bool(forKey: "showcase") }

    private var lastCells: [Double] {
        if let c = device.r2?.cellsVolts, c.count == 23, c.contains(where: { $0 > 0 }) { return c }
        return session.samples.last(where: { $0.cellsVolts.count == 23 })?.cellsVolts ?? []
    }

    // MARK: Display

    private var display: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                DotWord(text: demoLook ? "DEMO" : state.rawValue, on: demoLook ? Color(white: 0.62) : P.orange, off: P.dotOff)
                    .frame(height: 30)
                    .accessibilityLabel("State \(state.rawValue)")
                Spacer()
                if let sticker { verdictSticker(sticker) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                // The rolling-digit transition blurs the whole number on
                // every change (vImage convolve, measured 22 Oct): fine for
                // % while charging, too costly for Ah that change every few
                // seconds during a test.
                Text(heroValue)
                    .contentTransition(state == .test ? .identity : .numericText())
                    .animation(state == .test ? nil : .snappy(duration: 0.35), value: heroValue)
                    .font(.system(size: 120, weight: .semibold, design: .monospaced))
                    .kerning(-4)
                    .foregroundStyle(demoLook ? P.dim : P.dot)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text(heroUnit)
                    .font(.system(size: 36, weight: .medium, design: .monospaced))
                    .foregroundStyle(P.dim)
            }
            // A short stopped charge (the charger hands over to the test) is
            // saved but not announced while the test runs (owner 2026-10-22).
            if let done = charge.justFinished, state != .test,
               done.endedFull || done.endedAt.timeIntervalSince(done.startedAt) >= 300 { chargeDoneBanner(done) }
            if isCharging {
                chargeStats
                // Compact, phone-battery proportions (owner 2026-10-20: the
                // full-width bar read wrong on a big screen).
                ChargeBattery(percent: charge.percent, full: state == .full,
                              cells: lastCells, fast: charge.mode == "2A")
                    .frame(width: 360, height: 76)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                statRow
                if state == .test || state == .done {
                    SegwayRide(km: (session.measuredAh ?? 0) * Self.kmPerAh, lastKm: previousKm,
                               moving: state == .test)
                        .frame(height: 176)
                }
            }
            if demoLook {
                Text(tr("NO PACK CONNECTED · showing recorded demo data, not a battery"))
                    .font(.system(size: 11, weight: .bold, design: .monospaced)).kerning(1.2)
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color(red: 0.96, green: 0.65, blue: 0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            curveCaption
            LiveCurve(points: livePoints, window: liveWindow, cutoff: device.cutoffVoltage,
                      showCutoff: !session.samples.isEmpty)
                .frame(minHeight: 170, maxHeight: .infinity)
        }
        .padding(26)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ZStack { P.display; PulseGrid(active: state == .test || state == .charge) })
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    /// Points with real time stamps: the run, or the last 10 minutes at rest
    /// at one reading a second.
    private var livePoints: [(Date, Double)] {
        if !session.samples.isEmpty {
            return session.samples.compactMap { s in s.packVoltage.map { (s.time, $0) } }
        }
        return trace.points
    }

    /// Seconds shown across the curve: the whole run, or 10 minutes at rest.
    private var liveWindow: TimeInterval? {
        session.samples.isEmpty ? 600 : nil
    }

    /// The run when there is one; otherwise the last half hour at rest, so the
    /// display shows the pack settling instead of an empty box.
    private var curvePoints: [(Double, Double)] {
        if !session.samples.isEmpty {
            return session.samples.compactMap { s in s.packVoltage.map { (s.elapsed, $0) } }
        }
        guard let first = device.idleTrace.first?.at else { return [] }
        return device.idleTrace.map { ($0.at.timeIntervalSince(first), $0.volts) }
    }

    private var curveCaption: some View {
        Text(tr(!session.samples.isEmpty ? "THIS RUN · PACK VOLTS · LIVE" : (isCharging ? "CHARGING · LAST 10 MIN · LIVE" : "PACK AT REST · LAST 10 MIN · LIVE")))
            .font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.dim)
            .padding(.top, 8)
    }

    private var isCharging: Bool { state == .charge || state == .full }

    /// Segway's i2 figure: 38 km on a new 5.2 Ah pack (same rule as the sticker).
    static let kmPerAh = 38 / 5.2

    /// km of this pack's test before the one on the bench, for the ride's flag.
    private var previousKm: Double? {
        var hist = BatteryLibrary.shared.history(forSerial: session.info.serial).filter { !$0.wasReplay }
        if session.archived != nil, !hist.isEmpty { hist.removeLast() }
        return hist.last.map { $0.ahTotal * Self.kmPerAh }
    }

    /// While a test runs the Ah count is the number; while charging the % full;
    /// otherwise the pack voltage.
    private var heroValue: String {
        if isCharging { return charge.percent.map { "\($0)" } ?? "--" }
        switch state {
        case .test, .done, .stop:
            return session.measuredAh.map { String(format: "%.2f", $0) } ?? "0.00"
        default:
            return device.packVoltage.map { String(format: "%.1f", $0) } ?? "--"
        }
    }

    private var heroUnit: String {
        if isCharging { return "% full" }
        switch state { case .test, .done, .stop: return "Ah"; default: return "V" }
    }

    /// Plain-word verdict once there is a capacity to judge.
    private var sticker: String? {
        guard state == .done || state == .test, let ah = session.measuredAh, ah > 0.2 else {
            return state == .full ? "FULL · READY TO TEST" : nil
        }
        let pct = ah / 5.2 * 100
        let km = ah * Self.kmPerAh
        // While the test runs this is what came out so far, not what is left.
        let sofar = state == .test ? tr("SO FAR") + " · " : ""
        return sofar + String(format: "%.0f %% · ABOUT %.0f KM", pct, km)
    }

    private func verdictSticker(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .kerning(1.6)
            .foregroundStyle(Color.black)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(P.orange)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .rotationEffect(.degrees(2))
    }

    private var statRow: some View {
        let cells = lastCells
        let low = cells.min()
        let weakest = low.flatMap { l in cells.firstIndex(of: l) }.map { String(format: "C%02d", $0 + 1) }
        return HStack(alignment: .top, spacing: 28) {
            stat(tr("PACK"), device.packVoltage.map { String(format: "%.2f V", $0) } ?? "--")
            stat(tr("ENERGY"), session.wattHours.map { String(format: "%.0f Wh", $0) } ?? "--")
            stat(tr("TIME"), session.isRecording || session.archived != nil ? session.elapsedText : "--")
            stat(tr("WEAKEST"), low.map { String(format: "%@ · %.2f V", weakest ?? "", $0) } ?? "--",
                 info: tr("The cell with the lowest voltage right now. A pack is only as strong as its weakest cell."))
            stat(tr("SPREAD"), (cells.max().flatMap { mx in low.map { mx - $0 } }).map { String(format: "%.2f V", $0) } ?? "--",
                 info: tr("Highest cell minus lowest cell. Small (under 0.05 V at rest) means the cells are even. A big spread means one or more cells are behind."))
        }
    }

    private var chargeStats: some View {
        HStack(alignment: .top, spacing: 28) {
            stat(tr("TIME TO FULL"), state == .full ? "full" : (charge.timeToFull.map(Self.hm) ?? "--"))
            stat(tr("CHARGING FOR"), charge.startedAt.map { Self.hm(Date().timeIntervalSince($0)) } ?? "--")
            stat(tr("AH IN (EST.)"), String(format: "%.2f Ah", charge.ahIn))
            stat(tr("MODE"), charge.mode == "2A" ? "2 A" : "0.6 A")
            stat(tr("PACK"), device.packVoltage.map { String(format: "%.2f V", $0) } ?? "--")
        }
    }

    /// "68" on the original program's display, which is real volts (SSS word
    /// 1 / 10, confirmed 2026-10-20).
    static let balance68Real = 68.0

    static func hm(_ t: TimeInterval) -> String {
        let m = Int(t / 60); return m >= 60 ? String(format: "%d h %02d min", m / 60, m % 60) : "\(m) min"
    }

    private func chargeDoneBanner(_ r: ChargeRecord) -> some View {
        HStack(spacing: 12) {
            Image(systemName: r.endedFull ? "checkmark.seal.fill" : "pause.circle.fill").foregroundStyle(Color.black)
            Text(r.endedFull ? "Charge full" : "Charge stopped").font(.system(size: 13, weight: .bold, design: .monospaced))
            Text("\(r.durationText) · \(r.endVolts.map { String(format: "%.1f V", $0) } ?? "--") · \(String(format: "%.2f Ah in (est.)", r.ahInEstimate)) · saved to the pack's history")
                .font(.system(size: 12, design: .monospaced))
            Spacer()
            Button(tr("OK")) { charge.justFinished = nil }.buttonStyle(.plain).font(.system(size: 12, weight: .bold))
        }
        .foregroundStyle(Color.black)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(P.orange)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func stat(_ label: String, _ value: String, info: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(label).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.dim)
                if let info { InfoTip(info) }
            }
            Text(value).font(.system(size: 20, weight: .medium, design: .monospaced)).foregroundStyle(P.dot).lineLimit(1)
        }
    }

    // MARK: Charge time (IDEAS N28)

    /// Estimated time to 80 % and to full while charging, iOS-style bar with
    /// a slow light sweeping through the filled part.
    private var chargeTimeCard: some View {
        let pct = charge.percent ?? device.r2?.bmsCharge.map { Int((Double($0) / 255 * 100).rounded()) }
        let charging = state == .charge
        let toFull = charge.timeToFull
        let to80: TimeInterval? = {
            guard let t = toFull, let p = pct, p < 80, p < 100 else { return nil }
            return t * Double(80 - p) / Double(100 - p)
        }()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(tr("CHARGE TIME")).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.mute)
                InfoTip(tr("An estimate from how fast the pack is filling right now. The last part of a charge is slower, so the time to full can grow near the end."))
                Spacer()
                if charging { Text("⚡︎").font(.system(size: 11)).foregroundStyle(P.orange) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(pct.map { "\($0)" } ?? "--").font(.system(size: 26, weight: .bold, design: .monospaced)).foregroundStyle(P.ink)
                Text("%").font(.system(size: 14, weight: .semibold, design: .monospaced)).foregroundStyle(P.mute)
                Text(state == .full ? tr("full") : (charging ? tr("charging") : tr("not charging")))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(charging ? P.orange : P.mute).padding(.leading, 6)
            }
            GeometryReader { g in
                let w = g.size.width, fill = w * CGFloat(min(100, max(0, pct ?? 0))) / 100
                ZStack(alignment: .leading) {
                    Capsule().fill(P.mute.opacity(0.2))
                    Capsule().fill(charging || state == .full ? P.orange : P.mute.opacity(0.6)).frame(width: fill)
                    // The sweep is a Core Animation layer: no app work per frame.
                    if charging && motion != "minimal" { SweepLayer().frame(width: fill).clipShape(Capsule()) }
                    Rectangle().fill(P.ink.opacity(0.5)).frame(width: 1.5, height: 14).offset(x: w * 0.8)
                }
            }
            .frame(height: 10)
            HStack {
                Text("80 %  " + ((pct ?? 0) >= 80 ? "✓" : (charging ? (to80.map(Self.hm) ?? "--") : "--")))
                Spacer()
                Text("100 %  " + (state == .full ? "✓" : (charging ? (toFull.map(Self.hm) ?? "--") : "--")))
            }
            .font(.system(size: 11, design: .monospaced)).foregroundStyle(P.mute)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(P.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(P.line))
    }

    // MARK: Quick check (CHECK key)

    private var quickCard: some View {
        let r = quick.result.flatMap { BatteryLibrary.normalise($0.serial) == BatteryLibrary.normalise(session.info.serial) ? $0 : nil }
            ?? QuickCheck.load(serial: session.info.serial).first
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(tr("2-MINUTE CHECK · HOW MUCH EACH CELL DROPS")).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.mute)
                InfoTip(tr("Under load every cell's voltage drops a little. Healthy cells drop about the same. A cell that drops clearly more than the others (orange) is weak or has a bad connection."))
                Spacer()
                Text(quick.running ? quick.status : (r.map { Self.timeOnly($0.at) } ?? "")).font(.system(size: 10, design: .monospaced)).foregroundStyle(quick.running ? P.orange : P.mute)
            }
            if quick.running {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(P.mute.opacity(0.2))
                        Capsule().fill(P.orange).frame(width: g.size.width * min(1, CGFloat(quick.elapsed) / CGFloat(QuickCheck.seconds)))
                            .animation(.linear(duration: 1), value: quick.elapsed)
                    }
                }
                .frame(height: 6)
            }
            if let r, !quick.running {
                QuickDropBars(drops: r.dropMilliVolts).frame(height: 60)
                Text(QuickCheck.plain(r)).font(.system(size: 12)).foregroundStyle(P.ink).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(quick.running ? tr("Load on. Reading the cells…") : tr("Press CHECK 2 MIN to see which cell is weak, without a full test."))
                    .font(.system(size: 12)).foregroundStyle(P.mute)
            }
            if !quick.running {
                Text(tr("What it tells you: in 2 minutes you see if one cell is weaker than the others, so you know at once whether the pack needs a full test or a repair. It does not measure capacity (Ah) or range; for that run the full test in Workshop > Discharge."))
                    .font(.system(size: 11)).foregroundStyle(P.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(P.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            // Breathing border while the check runs: Core Animation, no app work per frame.
            ZStack {
                RoundedRectangle(cornerRadius: 14).strokeBorder(quick.running ? Color.clear : P.line, lineWidth: 1)
                if quick.running {
                    if motion == "minimal" { RoundedRectangle(cornerRadius: 14).strokeBorder(P.orange, lineWidth: 2) }
                    else { BreathLayer(shape: .border(radius: 14, width: 2), color: P.orange).allowsHitTesting(false) }
                }
            }
        )
    }

    private static func timeOnly(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f.string(from: d)
    }

    // MARK: Cells

    private var cellStrip: some View {
        let cells = lastCells
        let low = cells.min()
        // Orange only for a cell that stands out: 40 mV or more under the
        // median. Ties at the bottom of a healthy pack are not a finding.
        let median = cells.sorted()[safe: cells.count / 2]
        let marked: Double? = (low != nil && median != nil && median! - low! > 0.05) ? low : nil
        return VStack(alignment: .leading, spacing: 8) {
            Text(tr("CELLS · 2.0 – 3.6 V")).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.mute)
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(0..<23, id: \.self) { i in
                    let v = i < cells.count ? cells[i] : 0
                    VStack(spacing: 4) {
                        GeometryReader { g in
                            VStack { Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(v > 0 && v == marked ? P.orange : (v < DeviceController.cellFloorVolts && v > 0 ? P.alarm : P.ink))
                                    .frame(height: max(3, g.size.height * min(1, max(0, (v - 2.0) / 1.6))))
                                    .animation(.easeInOut(duration: 0.6), value: v)
                            }
                        }
                        Text("\(i + 1)").font(.system(size: 9, design: .monospaced)).foregroundStyle(P.mute)
                    }
                    .help(v > 0 ? String(format: "C%02d %.2f V", i + 1, v) : "no reading yet")
                }
            }
            .frame(height: 150)
            if cells.isEmpty {
                Text(tr("Waiting for the first cell read.")).font(.system(size: 11)).foregroundStyle(P.mute)
            }
        }
        .padding(18)
        .background(P.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(P.line))
    }

    // MARK: Side

    private var serialCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("PACK SERIAL")).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.mute)
            TextField(tr("type or scan"), text: $session.info.serial)
                .textFieldStyle(.plain)
                .font(.system(size: 24, weight: .semibold, design: .monospaced))
                .frame(height: 34)
                .foregroundStyle(P.ink)
            if let problem = session.info.serialProblem {
                Text(problem).font(.system(size: 11)).foregroundStyle(P.alarm)
            } else if session.info.serial.isEmpty {
                // One click brings back the last pack (owner 2026-10-20:
                // every restart meant typing the serial again).
                if !lastSerial.isEmpty {
                    Button { session.info.serial = lastSerial } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.uturn.backward")
                            Text(tr("Last pack") + ": " + lastSerial)
                        }
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(P.orange)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(P.orange.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Text(tr("Type or scan it before CHARGE or CHECK.")).font(.system(size: 11)).foregroundStyle(P.mute).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: session.info.serial) { v in
            if session.info.serialProblem == nil, v.count >= 8 { lastSerial = v }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(P.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(P.line))
    }

    private var keys: some View {
        HStack(spacing: 10) {
            BenchKey(device: device, command: .chargeOn, legend: "CHARGE", style: .light, lit: state == .charge || state == .full)
            // CHECK replaces TEST here (owner 2026-10-20): the full test lives in
            // Workshop > Discharge; Bench does the 2-minute cell check.
            BenchKey(device: device, command: .dischargeStart, legend: quick.running ? "CHECK…" : "CHECK 2 MIN", style: .go, lit: quick.running,
                     action: { quick.start(device: device, serial: session.info.serial) },
                     enabled: quick.canStart(device) && !quick.running,
                     confirmText: tr("Puts a light load (2 A) on the pack for 2 minutes and shows how much each cell drops. The full test is in Workshop > Discharge."),
                     busy: quick.running)
            BenchKey(device: device, command: .allStop, legend: "STOP", style: .stop, lit: false)
        }
        .frame(height: 96)
    }

    /// The Segway key's battery gauge, from the pack's own BMS.
    private var keyCard: some View {
        let bars = device.r2?.keyBars
        let pct = device.r2?.bmsCharge.map { Int((Double($0) / 255 * 100).rounded()) }
        return HStack(spacing: 14) {
            ZStack {
                // Teenage Engineering touch: a faint dot grid under the device.
                // While charging a slow green wave runs out from the key, while
                // discharging a red one (owner 21 Oct: slight, not loud).
                KeyDotGrid(tint: state == .charge ? DS.C.ok : ((state == .test || state == .check) ? P.alarm : nil))
                KeyGauge(bars: bars, percent: pct).padding(4)
            }
            .frame(width: 104, height: 104)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(tr("K1")).font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .foregroundStyle(Color.black).padding(.horizontal, 5).padding(.vertical, 2)
                        .background(P.orange).clipShape(RoundedRectangle(cornerRadius: 3))
                    Text(tr("KEY LEVEL")).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.mute)
                    InfoTip(tr("The bars the Segway's key would show. The pack guesses them itself; on an old pack the guess can be too high, so the Segway stops while the key still shows bars."))
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(bars.map(String.init) ?? "-").font(.system(size: 26, weight: .bold, design: .monospaced)).foregroundStyle(P.orange)
                    Text(tr("/ 8 bars")).font(.system(size: 16, weight: .semibold, design: .monospaced)).foregroundStyle(P.ink)
                }
                // 8-step meter, TE style: squares, the lit ones orange.
                HStack(spacing: 3) {
                    ForEach(0..<8, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill((bars ?? 0) > i ? P.orange : P.mute.opacity(0.25))
                            .frame(width: 13, height: 6)
                    }
                    Text("0-8").font(.system(size: 8, design: .monospaced)).foregroundStyle(P.mute).padding(.leading, 4)
                }
                Text(tr("What the Segway key would show: the pack's own estimate, not a measurement."))
                    .font(.system(size: 10)).foregroundStyle(P.mute).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(P.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(P.line))
    }

    private var watchingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("WATCHING")).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.mute)
            line(tr("Link"), device.isSimulated ? "replay" : (device.link.isConnected ? "live" : "none"))
            line(tr("Charge mode"), device.r1?.chargeMode == "2A" ? "2 A" : "0.6 A")
            HStack {
                Text(tr("Cutoff")).foregroundStyle(P.mute)
                Spacer()
                // Balance 68 = "68" on the original's display = word1 680 = a
                // real 68 V (scale corrected 20 Oct): the community's standard (IDEAS M4).
                Picker("", selection: Binding(
                    get: { abs(device.cutoffVoltage - Self.balance68Real) < 1 ? 1 : 0 },
                    set: { device.cutoffVoltage = $0 == 1 ? Self.balance68Real : 60 })) {
                    Text(tr("60 V real")).tag(0)
                    Text(tr("Balance 68")).tag(1)
                }
                .pickerStyle(.segmented).frame(width: 190)
                .disabled(device.isDischarging)
            }
            .font(.system(size: 12, design: .monospaced))
            HStack(spacing: 4) {
                line(tr("Cell floor"), String(format: "%.1f V", DeviceController.cellFloorVolts))
                InfoTip(tr("Safety stop: a test stops at once if any single cell falls below this, even before the pack reaches the cutoff. Cutoff 60 V = the manual's standard; Balance 68 = the original program's old results."))
            }
            if let temps = device.r2?.tempsCelsius, let t = temps.max() {
                line(tr("Pack temp"), String(format: "%.1f °C", t))
            }
            if let reason = device.stopReason {
                Text(reason).font(.system(size: 11)).foregroundStyle(P.alarm).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(P.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(P.line))
    }

    private var alertsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("ALERTS TO IPHONE")).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.mute)
            Toggle(tr("Via iCloud Reminders"), isOn: $alerts.enabled)
                .font(.system(size: 12, design: .monospaced))
            Text(tr("Run finished · not saved · safety stop · charge full · cable lost"))
                .font(.system(size: 11)).foregroundStyle(P.mute).fixedSize(horizontal: false, vertical: true)
            Text(alerts.status).font(.system(size: 11, design: .monospaced)).foregroundStyle(P.ink)
                .fixedSize(horizontal: false, vertical: true)
            Button(tr("Send test alert")) {
                alerts.send("test", title: "Plateau test alert", notes: "If this rang on the iPhone, alerts work.", quiet: 0)
            }
            .disabled(!alerts.enabled)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(P.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(P.line))
    }

    /// The pack's previous result, when its serial is in the Library: what to
    /// compare today's test with.
    private var lastRunCard: some View {
        let hist = BatteryLibrary.shared.history(forSerial: session.info.serial).filter { !$0.wasReplay }
        return VStack(alignment: .leading, spacing: 8) {
            Text(tr("LAST RESULT OF THIS PACK")).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.mute)
            if let t = hist.last {
                HStack(alignment: .firstTextBaseline) {
                    Text(String(format: "%.2f", t.ahTotal)).font(.system(size: 26, weight: .semibold, design: .monospaced)).foregroundStyle(P.ink)
                    Text(tr("Ah")).font(.system(size: 12, design: .monospaced)).foregroundStyle(P.mute)
                    Spacer()
                    Text(String(format: "%.0f Wh", t.wattHours)).font(.system(size: 12, design: .monospaced)).foregroundStyle(P.ink)
                }
                Text("\(t.dateText) · \(hist.count) test\(hist.count == 1 ? "" : "s")").font(.system(size: 11, design: .monospaced)).foregroundStyle(P.mute)
                // The cell story of that test in one plain line (owner, 21 Oct).
                if let b = CellBehaviourStore.behaviour(for: t) {
                    Text(b.plainHeadline).font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(b.order.isEmpty ? P.ink : P.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(tr(session.info.serial.isEmpty ? "Type the serial to see this pack's history." : "No earlier test of this pack."))
                    .font(.system(size: 11)).foregroundStyle(P.mute)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(P.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(P.line))
    }

    /// What happened since the app opened, newest first.
    private var sessionCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("TESTS FINISHED TODAY")).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.mute)
            let today = BatteryLibrary.shared.tests.filter { Calendar.current.isDateInToday($0.startedAt) && !$0.wasReplay }
            if today.isEmpty {
                Text(tr("None yet. A test appears here when it ends and is saved.")).font(.system(size: 11)).foregroundStyle(P.mute)
            }
            ForEach(today.prefix(5), id: \.id) { t in
                HStack {
                    Text(t.serial.isEmpty ? "unknown" : t.serial).font(.system(size: 11, design: .monospaced))
                    Spacer()
                    Text(String(format: "%.2f Ah", t.ahTotal)).font(.system(size: 11, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(P.ink)
            }
            if !session.info.serial.isEmpty, !today.contains(where: { BatteryLibrary.normalise($0.serial) == BatteryLibrary.normalise(session.info.serial) }) {
                Divider().overlay(P.line)
                Text("On the bench now: \(session.info.serial), not tested today. Press CHECK 2 MIN to start.")
                    .font(.system(size: 11)).foregroundStyle(P.ink).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(P.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(P.line))
    }

    private func line(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundStyle(P.mute); Spacer(); Text(v).foregroundStyle(P.ink) }
            .font(.system(size: 12, design: .monospaced))
    }
}

// MARK: - Palette

/// Plateau's palette: Teenage Engineering grey body, black display, one orange.
/// Kept apart from `DS` so the original-style pages do not change.
enum P {
    static let body = Color("pl.body", light: 0xE6E4DF, dark: 0x1A1B1D)
    static let card = Color("pl.card", light: 0xFFFFFF, dark: 0x232427)
    static let line = Color("pl.line", light: 0xCFCDC7, dark: 0x34363A)
    static let ink = Color("pl.ink", light: 0x141516, dark: 0xF2F1ED)
    static let mute = Color("pl.mute", light: 0x8A8984, dark: 0x8A8B8C)
    static let display = Color("pl.disp", light: 0x0E0F10, dark: 0x0B0C0D)
    static let dot = Color(red: 0.949, green: 0.945, blue: 0.929)
    static let dim = Color(red: 0.43, green: 0.435, blue: 0.44)
    static let dotOff = Color(red: 0.137, green: 0.145, blue: 0.153)
    static let orange = Color(red: 1.0, green: 0.373, blue: 0.122)
    static let alarm = Color(red: 0.85, green: 0.2, blue: 0.2)
    /// A cell that stayed above the others (CellBehaviour). Only used there.
    static let high = Color("pl.high", light: 0x2F6FD0, dark: 0x5B9BF0)
    static let gap: CGFloat = 18
}

// MARK: - Pieces

/// A word in a 5 x 7 dot matrix, the instrument's voice.
struct DotWord: View {
    let text: String
    let on: Color
    let off: Color

    static let glyphs: [Character: [String]] = [
        "A": ["01110","10001","10001","11111","10001","10001","10001"],
        "C": ["01111","10000","10000","10000","10000","10000","01111"],
        "D": ["11110","10001","10001","10001","10001","10001","11110"],
        "E": ["11111","10000","10000","11110","10000","10000","11111"],
        "F": ["11111","10000","10000","11110","10000","10000","10000"],
        "G": ["01111","10000","10000","10011","10001","10001","01111"],
        "H": ["10001","10001","10001","11111","10001","10001","10001"],
        "I": ["01110","00100","00100","00100","00100","00100","01110"],
        "L": ["10000","10000","10000","10000","10000","10000","11111"],
        "N": ["10001","11001","10101","10011","10001","10001","10001"],
        "O": ["01110","10001","10001","10001","10001","10001","01110"],
        "P": ["11110","10001","10001","11110","10000","10000","10000"],
        "R": ["11110","10001","10001","11110","10100","10010","10001"],
        "S": ["01111","10000","10000","01110","00001","00001","11110"],
        "T": ["11111","00100","00100","00100","00100","00100","00100"],
        "U": ["10001","10001","10001","10001","10001","10001","01110"],
        "B": ["11110","10001","10001","11110","10001","10001","11110"],
        "J": ["00111","00010","00010","00010","00010","10010","01100"],
        "K": ["10001","10010","10100","11000","10100","10010","10001"],
        "M": ["10001","11011","10101","10101","10001","10001","10001"],
        "Q": ["01110","10001","10001","10001","10101","10010","01101"],
        "V": ["10001","10001","10001","10001","10001","01010","00100"],
        "W": ["10001","10001","10001","10101","10101","10101","01010"],
        "X": ["10001","10001","01010","00100","01010","10001","10001"],
        "Y": ["10001","10001","01010","00100","00100","00100","00100"],
        "Z": ["11111","00001","00010","00100","01000","10000","11111"],
        "0": ["01110","10001","10011","10101","11001","10001","01110"],
        "1": ["00100","01100","00100","00100","00100","00100","01110"],
        "2": ["01110","10001","00001","00010","00100","01000","11111"],
        "3": ["11110","00001","00001","01110","00001","00001","11110"],
        "4": ["00010","00110","01010","10010","11111","00010","00010"],
        "5": ["11111","10000","11110","00001","00001","10001","01110"],
        "6": ["00110","01000","10000","11110","10001","10001","01110"],
        "7": ["11111","00001","00010","00100","01000","01000","01000"],
        "8": ["01110","10001","10001","01110","10001","10001","01110"],
        "9": ["01110","10001","10001","01111","00001","00010","01100"],
        "-": ["00000","00000","00000","11111","00000","00000","00000"],
        " ": ["00000","00000","00000","00000","00000","00000","00000"],
    ]

    var body: some View {
        Canvas { ctx, size in
            let chars = Array(text)
            let cols = max(1, chars.count * 6 - 1)
            let pitch = min(size.height / 7, size.width / CGFloat(cols))
            let r = pitch * 0.38
            for (ci, ch) in chars.enumerated() {
                let rows = Self.glyphs[ch] ?? Array(repeating: "00000", count: 7)
                for (ry, row) in rows.enumerated() {
                    for (cx, bit) in row.enumerated() {
                        let x = (CGFloat(ci * 6 + cx) + 0.5) * pitch
                        let y = (CGFloat(ry) + 0.5) * pitch
                        let rect = CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)
                        ctx.fill(Path(ellipseIn: rect), with: .color(bit == "1" ? on : off))
                    }
                }
            }
        }
        .frame(width: CGFloat(max(1, text.count * 6 - 1)) * 30 / 7)
    }
}

/// The run so far: pack voltage against time, the cutoff dashed in orange.
struct PlateauCurve: View {
    let points: [(Double, Double)]
    let cutoff: Double
    var showCutoff = true

    var body: some View {
        Canvas { ctx, size in
            let pts = points
            let hi = pts.map(\.1).max() ?? 78
            let lo = pts.map(\.1).min() ?? cutoff
            // During a run the scale reaches the cutoff; at rest it hugs the data.
            let vmax = showCutoff ? max(78, hi + 0.5) : hi + 0.5
            let vmin = showCutoff ? min(cutoff - 2, lo) : lo - 0.5
            let tmax = max(60, pts.last?.0 ?? 60)
            func p(_ t: Double, _ v: Double) -> CGPoint {
                CGPoint(x: t / tmax * size.width, y: size.height - (v - vmin) / max(0.1, vmax - vmin) * size.height)
            }
            if showCutoff {
                var cut = Path()
                cut.move(to: p(0, cutoff)); cut.addLine(to: p(tmax, cutoff))
                ctx.stroke(cut, with: .color(P.orange), style: StrokeStyle(lineWidth: 1.5, dash: [4, 6]))
            }
            guard pts.count > 1 else { return }
            var path = Path()
            path.move(to: p(pts[0].0, pts[0].1))
            for q in pts.dropFirst() { path.addLine(to: p(q.0, q.1)) }
            ctx.stroke(path, with: .color(P.dot), lineWidth: 2.5)
            if let last = pts.last {
                let c = p(last.0, last.1)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(P.orange))
            }
        }
        .overlay(alignment: .center) {
            if points.count < 2 {
                Text(tr("The curve draws here once readings arrive."))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(P.dim)
            }
        }
    }
}

/// A big square key with a lamp, TE style. Uses the same commands and the same
/// confirmation as the original-style keys.
struct BenchKey: View {
    @ObservedObject var device: DeviceController
    let command: Command
    let legend: String
    let style: Style
    let lit: Bool

    var action: (() -> Void)? = nil
    var enabled: Bool = true
    var confirmText: String? = nil
    /// Busy: the key stays bright, its lamp breathes orange, clicks do nothing.
    var busy: Bool = false

    enum Style { case light, go, stop }
    @State private var confirming = false

    var body: some View {
        Button {
            if command.needsConfirmation || action != nil { confirming = true } else { device.run(command) }
        } label: {
            VStack(alignment: .leading) {
                ZStack {
                    Circle()
                        .fill(lamp)
                        .frame(width: 18, height: 18)
                        .shadow(color: lit && !busy ? P.orange.opacity(0.8) : .clear, radius: 6)
                    // Busy: the lamp breathes orange (Core Animation).
                    if busy && UserDefaults.standard.string(forKey: Motion.key) != "minimal" {
                        BreathLayer(shape: .dot(diameter: 18), color: P.orange, period: 2.4).frame(width: 30, height: 30)
                    }
                }
                .frame(width: 18, height: 18)
                Spacer()
                Text(legend).font(.system(size: 11, weight: .bold, design: .monospaced)).kerning(1.6)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .foregroundStyle(style == .stop ? Color.white : Color.black)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(style == .stop
                          ? LinearGradient(colors: [Color(white: 0.17), Color(white: 0.07)], startPoint: .top, endPoint: .bottom)
                          : LinearGradient(colors: [Color(white: 0.985), Color(white: 0.89)], startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.22), radius: 0, y: 4)
            )
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(P.orange, lineWidth: busy ? 2 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyTravel())
        .disabled(!command.isEnabled || (!enabled && !busy))
        .allowsHitTesting(!busy)
        .accessibilityLabel(legend)
        .help(action == nil ? command.title : legend)
        .confirmationDialog(action == nil ? command.title : legend, isPresented: $confirming) {
            Button(action == nil ? command.title : tr("Start"), role: .destructive) { if let action { action() } else { device.run(command) } }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(confirmText ?? tr("This acts on the battery. The SS01's own 40 V floor, 15-second watchdog, over-temperature cutoff and fuse still apply independently of this app."))
        }
    }

    private var lamp: Color {
        switch style {
        case .stop: return Color(white: 0.92)
        case .go: return lit ? P.orange : P.orange.opacity(0.55)
        case .light: return lit ? P.orange : Color(white: 0.17)
        }
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// A real key: pressed, it travels down onto its shadow and springs back.
struct KeyTravel: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: configuration.isPressed ? 3 : 0)
            .brightness(configuration.isPressed ? -0.05 : 0)
            .animation(.spring(response: 0.18, dampingFraction: 0.55), value: configuration.isPressed)
    }
}


/// One pack-voltage reading a second while the Bench is open, last 30 min.
@MainActor
final class LiveTrace: ObservableObject {
    @Published private(set) var points: [(Date, Double)] = []
    func reset() { points = [] }

    /// Fill the last 10 minutes from the app's own log at launch, so the
    /// curve is never a lone squiggle after a restart (IDEAS L1).
    func seed(simulated: Bool) {
        guard points.isEmpty, let h = try? FileHandle(forReadingFrom: Telemetry.logURL) else { return }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: end > 3_000_000 ? end - 3_000_000 : 0)
        guard let data = try? h.readToEnd(), let text = String(data: data, encoding: .utf8) else { return }
        let iso = ISO8601DateFormatter()
        let cut = Date().addingTimeInterval(-600)
        var out: [(Date, Double)] = []
        for line in text.split(separator: "\n") {
            guard let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let ts = d["t"] as? String, let t = iso.date(from: ts), t >= cut,
                  (d["simulated"] as? Bool ?? false) == simulated,
                  let v = (d["sss_pack_v"] as? Double) ?? (d["pack_v"] as? Double), (40...100).contains(v) else { continue }
            if let last = out.last, t.timeIntervalSince(last.0) < 0.5 { continue }
            out.append((t, v))
        }
        points = out
    }
    func add(_ v: Double) {
        // No reading while the pack is unplugged: a 0 would pull the curve
        // down to the floor and squash the scale (owner screenshot 22 Oct).
        guard (40...100).contains(v) else { return }
        let now = Date()
        if let last = points.last, now.timeIntervalSince(last.0) < 0.5 { return }
        points.append((now, v))
        let cut = now.addingTimeInterval(-1800)
        if let i = points.firstIndex(where: { $0.0 >= cut }), i > 0 { points.removeFirst(i) }
    }
}

/// The curve, redrawn every display frame. Readings come once a second; in
/// between, the time axis keeps sliding and the head of the line glides from
/// the last reading to the new one, so it moves smoothly instead of jumping.
/// The line is a 9-reading average drawn with midpoint curves (no overshoot)
/// on a steady scale at least 2 V tall.
struct LiveCurve: View {
    let points: [(Date, Double)]
    let window: TimeInterval?          // nil = whole run
    let cutoff: Double
    var showCutoff = true

    @Environment(\.controlActiveState) private var windowState

    var body: some View {
        // 20 fps is plenty for a curve that moves once a second; stopped
        // while the window is in the background (overnight charges).
        TimelineView(.animation(minimumInterval: 1.0)) { tl in
            Canvas { ctx, size in draw(ctx, size, now: tl.date) }
        }
        .overlay(alignment: .center) {
            if points.count < 2 {
                Text(tr("The curve draws here once readings arrive."))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(P.dim)
            }
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, now: Date) {
        guard points.count > 1, let first = points.first else { return }
        let start = window.map { now.addingTimeInterval(-$0) } ?? first.0
        let span = max(60, now.timeIntervalSince(start))
        var vis = points.filter { $0.0 >= start.addingTimeInterval(-5) }
        guard vis.count > 1 else { return }
        // Smooth over 9 readings (about 9 s): single readings step 20 mV.
        let raw = vis.map(\.1)
        for i in vis.indices {
            let w = raw[max(0, i - 4)...min(raw.count - 1, i + 4)]
            vis[i].1 = w.reduce(0, +) / Double(w.count)
        }
        // head glides to the newest reading over one second
        let n = vis.count
        let tLast = vis[n - 1].0
        let k = min(1, max(0, now.timeIntervalSince(tLast)))
        let headV = vis[n - 2].1 + (vis[n - 1].1 - vis[n - 2].1) * k
        // A steady scale: at least 2 V tall, snapped to 0.5 V, so rest noise
        // stays a flat line instead of being zoomed into spikes.
        let vals = vis.map(\.1)
        let mid = ((vals.min() ?? 0) + (vals.max() ?? 0)) / 2
        let half = max(1.0, ((vals.max() ?? 0) - (vals.min() ?? 0)) / 2 + 0.3)
        var lo = ((mid - half) * 2).rounded(.down) / 2, hi = ((mid + half) * 2).rounded(.up) / 2
        if showCutoff { lo = min(lo, cutoff - 1); hi = max(hi, 78) }
        func pt(_ t: Date, _ v: Double) -> CGPoint {
            CGPoint(x: t.timeIntervalSince(start) / span * size.width,
                    y: size.height - (v - lo) / max(0.01, hi - lo) * size.height)
        }
        if showCutoff {
            var cut = Path()
            cut.move(to: pt(start, cutoff)); cut.addLine(to: pt(now, cutoff))
            ctx.stroke(cut, with: .color(P.orange), style: StrokeStyle(lineWidth: 1.5, dash: [4, 6]))
        }
        // Before the first reading: a dim flat line at that value from the
        // left edge, so the curve always spans the window.
        if window != nil, let f = vis.first, f.0 > start {
            var lead = Path()
            lead.move(to: CGPoint(x: 0, y: pt(f.0, f.1).y)); lead.addLine(to: pt(f.0, f.1))
            ctx.stroke(lead, with: .color(P.dot.opacity(0.25)), style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [2, 8]))
        }
        var pts = vis.dropLast().map { pt($0.0, $0.1) }
        pts.append(pt(now, headV))
        var path = Path()
        path.move(to: pts[0])
        if pts.count > 2 {
            for i in 1..<(pts.count - 1) {
                let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
                path.addQuadCurve(to: mid, control: pts[i])
            }
        }
        path.addLine(to: pts[pts.count - 1])
        // Filled glow under the line, TE orange fading to nothing.
        var area = path
        area.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: size.height))
        area.addLine(to: CGPoint(x: pts[0].x, y: size.height))
        area.closeSubpath()
        ctx.fill(area, with: .linearGradient(Gradient(colors: [P.orange.opacity(0.28), P.orange.opacity(0.0)]),
                 startPoint: CGPoint(x: 0, y: (pts.map(\.y).min() ?? 0)), endPoint: CGPoint(x: 0, y: size.height)))
        ctx.stroke(path, with: .color(P.dot), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        // TE-style scale: three volt ticks on the right, mono, with plates.
        for v in [lo, (lo + hi) / 2, hi] {
            let y = pt(now, v).y
            var tick = Path(); tick.move(to: CGPoint(x: 0, y: y)); tick.addLine(to: CGPoint(x: size.width - 58, y: y))
            ctx.stroke(tick, with: .color(P.dot.opacity(0.07)), style: StrokeStyle(lineWidth: 1, dash: [2, 5]))
            ctx.draw(Text(String(format: "%.1f V", v)).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundColor(P.dim),
                     at: CGPoint(x: size.width - 4, y: min(max(y, 8), size.height - 18)), anchor: .trailing)
        }
        let span0 = Int(span / 60)
        ctx.draw(Text("-\(span0) \(tr("MIN"))").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(P.dim),
                 at: CGPoint(x: 4, y: size.height - 6), anchor: .leading)
        ctx.draw(Text(tr("NOW")).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(P.orange),
                 at: CGPoint(x: size.width - 70, y: size.height - 6), anchor: .trailing)
        let h = pts[pts.count - 1]
        // breathing halo on the head: the instrument is live
        let pulse = 0.5 + 0.5 * sin(now.timeIntervalSinceReferenceDate * 3)
        ctx.fill(Path(ellipseIn: CGRect(x: h.x - 12, y: h.y - 12, width: 24, height: 24)), with: .color(P.orange.opacity(0.18 * pulse)))
        ctx.fill(Path(ellipseIn: CGRect(x: h.x - 6, y: h.y - 6, width: 12, height: 12)), with: .color(P.orange))
    }
}


/// The charging picture: a battery that fills with the BMS level, with a
/// light sweeping through it while charge goes in (IDEAS M1).
/// The charging battery, dot-matrix style (owner 2026-10-20: "be creative,
/// keep the style"). 23 columns are the 23 real cells, each filled to its own
/// level, so a lagging cell is visible inside the battery. A yellow bolt on
/// the left glows, and dots of current flow from it into the pack: faster at
/// 2 A than at 0.6 A. Full: green and still.
struct ChargeBattery: View {
    let percent: Int?
    let full: Bool
    var cells: [Double] = []
    var fast = false
    @AppStorage(Motion.key) private var motion = "full"
    private var still: Bool { full || motion == "minimal" }

    private static let bolt = Color(red: 1.0, green: 0.84, blue: 0.04)   // #FFD60A
    private static let green = Color(red: 0.24, green: 0.84, blue: 0.55)
    private let rows = 6

    /// 0...1 per cell: LiFePO4 at rest/charging, 2.9 V empty-ish to 3.45 V full.

    private var levels: [Double] {
        if cells.count == 23, cells.contains(where: { $0 > 0 }) {
            return cells.map { min(1, max(0, ($0 - 2.9) / 0.55)) }
        }
        return Array(repeating: Double(percent ?? 0) / 100, count: 23)
    }

    var body: some View {
        // Static picture in SwiftUI; the moving parts (bolt glow, current dots,
        // twinkling top dots) are Core Animation layers (DotLayer): no app
        // work per frame. Rebuilt only when the levels change.
        let token = "\(full)\(fast)\(motion)\(levels.map { Int($0 * 100) })"
        HStack(spacing: 6) {
            ZStack {
                DotLayer(token: "glow\(still)") { size in
                    still ? [] : [.init(x: size.width / 2, y: size.height / 2, r: 13, color: Self.bolt,
                                       anim: .init(duration: 2.4, phase: 0, opacity: [0.06, 0.28, 0.06], keys: [0, 0.5, 1]))]
                }
                Image(systemName: "bolt.fill")
                    .font(.system(size: 24, weight: .heavy))
                    .foregroundStyle(full ? Self.green : Self.bolt)
            }
            .frame(width: 26)
            ZStack {
                Canvas { ctx, size in draw(ctx, size, 0) }
                DotLayer(token: token) { size in movingDots(size) }
            }
        }
        .accessibilityLabel("Battery \(percent ?? 0) percent")
    }

    /// Geometry shared by the static picture and the moving dots.
    private func layout(_ size: CGSize) -> (flowW: CGFloat, inner: CGRect, cw: CGFloat, rh: CGFloat, r: CGFloat) {
        let flowW: CGFloat = 46, capW: CGFloat = 6
        let body = CGRect(x: flowW + 4, y: 1, width: size.width - flowW - 4 - capW - 3, height: size.height - 2)
        let inner = body.insetBy(dx: 9, dy: 9)
        let cw = inner.width / 23, rh = inner.height / CGFloat(rows)
        return (flowW, inner, cw, rh, min(cw, rh) * 0.36)
    }

    private func movingDots(_ size: CGSize) -> [DotLayer.Dot] {
        guard !still else { return [] }
        var dots: [DotLayer.Dot] = []
        let g = layout(size), midY = size.height / 2
        // Current flowing in: three dots run along the track, faster at 2 A.
        let period = 1 / (fast ? 1.4 : 0.6)
        for k in 0..<3 {
            dots.append(.init(x: 0, y: midY, r: 2.5, color: Self.bolt,
                              anim: .init(duration: period, phase: Double(k) / 3, opacity: [0.35, 1, 0.35],
                                          keys: [0, 0.5, 1], travelX: g.flowW)))
        }
        // The top dot of each column twinkles, out of step.
        let lv = levels, low = lv.min() ?? 0, med = lv.sorted()[11]
        for c in 0..<23 {
            let lit = Int((lv[c] * Double(rows)).rounded(.up))
            guard lit > 0 else { continue }
            let lagging = med - lv[c] > 0.12 && lv[c] == low
            let cx = g.inner.minX + g.cw * (CGFloat(c) + 0.5)
            let cy = g.inner.maxY - g.rh * (CGFloat(lit - 1) + 0.5)
            let raw = Double(c) * 0.7 / (2 * Double.pi)
            dots.append(.init(x: cx, y: cy, r: g.r, color: lagging ? P.alarm : P.orange,
                              anim: .init(duration: 2 * Double.pi / 3, phase: raw - floor(raw),
                                          opacity: [0.1, 1, 0.1], keys: [0, 0.5, 1])))
        }
        return dots
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ t: Double) {
        let flowW: CGFloat = 46, capW: CGFloat = 6
        let tone = full ? Self.green : P.orange
        // current flowing in: a dotted track with dots moving right
        let midY = size.height / 2
        let speed = fast ? 1.4 : 0.6
        for i in 0..<5 {
            let x = CGFloat(i) * 10 + 3
            ctx.fill(Path(ellipseIn: CGRect(x: x - 1.2, y: midY - 1.2, width: 2.4, height: 2.4)), with: .color(P.mute.opacity(0.35)))
        }
        if false {   // drawn by DotLayer now
            for k in 0..<3 {
                let ph = (t * speed + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                let x = CGFloat(ph) * flowW
                let a = sin(ph * .pi)
                ctx.fill(Path(ellipseIn: CGRect(x: x - 2.5, y: midY - 2.5, width: 5, height: 5)), with: .color(Self.bolt.opacity(0.35 + 0.65 * a)))
            }
        }
        // battery body
        let body = CGRect(x: flowW + 4, y: 1, width: size.width - flowW - 4 - capW - 3, height: size.height - 2)
        ctx.stroke(Path(roundedRect: body, cornerRadius: 12), with: .color(P.dot.opacity(0.7)), lineWidth: 2)
        ctx.fill(Path(roundedRect: CGRect(x: body.maxX + 3, y: midY - size.height * 0.15, width: capW, height: size.height * 0.3), cornerRadius: 2.5),
                 with: .color(P.dot.opacity(0.7)))
        // dot matrix: 23 columns (cells) x rows
        let inner = body.insetBy(dx: 9, dy: 9)
        let lv = levels
        let cw = inner.width / 23, rh = inner.height / CGFloat(rows)
        let r = min(cw, rh) * 0.36
        let low = lv.min() ?? 0, med = lv.sorted()[11]
        for c in 0..<23 {
            let lit = Int((lv[c] * Double(rows)).rounded(.up))
            let lagging = !full && med - lv[c] > 0.12 && lv[c] == low
            for row in 0..<rows {
                let cx = inner.minX + cw * (CGFloat(c) + 0.5)
                let cy = inner.maxY - rh * (CGFloat(row) + 0.5)
                let on = row < lit
                var col: Color = on ? (lagging ? P.alarm : tone) : P.mute.opacity(0.18)
                if on && row == lit - 1 && !still {
                    col = .clear   // the twinkling top dot is a DotLayer dot
                }
                ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r)), with: .color(col))
            }
        }
    }
}


/// Teenage Engineering touch: a dot grid behind the display with a slow wave
/// of light running through it. Calm at rest, brighter and faster while a test
/// or a charge runs.
/// The dot grid behind the key gauge. Grey and still at rest; with a tint, a
/// soft wave of that colour runs outward from the centre every 2.4 s.
struct KeyDotGrid: View {
    let tint: Color?
    @AppStorage(Motion.key) private var motion = "full"

    var body: some View {
        // Core Animation (DotLayer): no app work per frame.
        DotLayer(token: (tint.map { "\($0)" } ?? "rest") + motion) { size in
            var dots: [DotLayer.Dot] = []
            let step: CGFloat = 9
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let maxR = hypot(size.width, size.height) / 2
            var y: CGFloat = 4
            while y < size.height {
                var x: CGFloat = 4
                while x < size.width {
                    var d = DotLayer.Dot(x: x + 0.8, y: y + 0.8, r: 0.8, color: P.mute.opacity(0.35))
                    if let tint, motion == "minimal" {
                        d.color = tint.opacity(0.45)          // still, but in the state's colour
                    } else if let tint {
                        // A wave runs outward from the centre every 2.4 s.
                        let r = Double(hypot(x - c.x, y - c.y) / maxR)
                        let k = peakKeys(rest: 0.22, peak: 0.8, width: 0.4)
                        d.color = tint
                        d.anim = .init(duration: 2.4, phase: (0.5 - r).truncatingRemainder(dividingBy: 1) + 1,
                                       opacity: k.values, scale: [1, 1, 1.55, 1, 1], keys: k.keys)
                    }
                    dots.append(d)
                    x += step
                }
                y += step
            }
            return dots
        }
        .allowsHitTesting(false)
    }
}

struct PulseGrid: View {
    var active = false
    @AppStorage(Motion.key) private var motion = "full"

    var body: some View {
        // Pre-rendered (owner's idea): grey dots drawn once, orange crest dots
        // drawn once, shown only through a moving band of light. 3 layers.
        PaintedLayers(token: (active ? "active" : "rest") + motion) { size in
            let step: CGFloat = 18
            let speed = active ? 0.9 : 0.45
            let amp: CGFloat = active ? 0.30 : 0.18
            // One dot in the middle of an 18 pt tile; the tile repeats (pattern).
            func grid(_ r: CGFloat, _ color: CGColor) -> (CGContext, CGSize) -> Void {
                { ctx, _ in
                    ctx.setFillColor(color)
                    ctx.fillEllipse(in: CGRect(x: step / 2 - r, y: step / 2 - r, width: 2 * r, height: 2 * r))
                }
            }
            let base = grid(1.1, cgc(P.dot, 0.06))
            let crest = grid(2.0, cgc(P.orange, 0.06 + amp))
            // Wave direction and length from the 20 Oct formula: phase = 0.012 x - 0.006 y.
            let k = (x: 0.012, y: -0.006)
            let kl = (k.x * k.x + k.y * k.y).squareRoot()
            let dir = CGPoint(x: k.x / kl, y: k.y / kl)
            let lambda = CGFloat(2 * Double.pi / kl)
            let period = Double.pi / speed
            let tile = CGSize(width: step, height: step)
            if motion == "minimal" { return [.init(draw: base, tile: tile)] }
            return [
                .init(draw: base, tile: tile),
                .init(draw: crest, animate: { layer, _ in
                    guard let m = layer.mask else { return }
                    let a = CABasicAnimation(keyPath: "position")
                    a.fromValue = m.position
                    a.toValue = CGPoint(x: m.position.x + dir.x * lambda, y: m.position.y + dir.y * lambda)
                    a.duration = period
                    m.add(calm(a), forKey: "wave")
                }, mask: { s in
                    let L = (s.width * s.width + s.height * s.height).squareRoot() + 2 * lambda
                    let g = CAGradientLayer()
                    g.bounds = CGRect(x: 0, y: 0, width: L, height: L)
                    g.position = CGPoint(x: s.width / 2, y: s.height / 2)
                    g.startPoint = CGPoint(x: 0, y: 0.5); g.endPoint = CGPoint(x: 1, y: 0.5)
                    var colors: [CGColor] = [], locs: [NSNumber] = []
                    let w = lambda * 0.09
                    var c: CGFloat = 0
                    while c < L + lambda {
                        for (dx, a) in [(-w, 0.0), (0, 1.0), (w, 0.0)] {
                            let p = (c + dx) / L
                            if p >= 0 && p <= 1 { colors.append(NSColor.white.withAlphaComponent(a).cgColor); locs.append(NSNumber(value: Double(p))) }
                        }
                        c += lambda
                    }
                    g.colors = colors; g.locations = locs
                    g.setAffineTransform(CGAffineTransform(rotationAngle: atan2(dir.y, dir.x)))
                    return g
                }, tile: tile)
            ]
        }
        .allowsHitTesting(false)
    }
}
