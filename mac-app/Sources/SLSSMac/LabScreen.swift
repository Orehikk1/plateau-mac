import SwiftUI

/// LAB room (IDEAS N21/N22, owner 2026-10-20): new measurements are tried
/// here first; the good ones move to Pack, Report or Cells later. Three
/// sections, the six features the owner kept: CELLS (drop under load,
/// weakest cell across tests), PACK (key gauge against measured Ah, 2-minute
/// quick check), FLEET (pairs, fault log). Measurements only, never advice.
struct LabScreen: View {
    @ObservedObject var device: DeviceController
    @ObservedObject var session: TestSession
    @ObservedObject private var library = BatteryLibrary.shared
    @ObservedObject private var quick = QuickCheck.shared
    @AppStorage("lab.selected") private var selected: String = ""
    @AppStorage("lab.hideGuide") private var hideGuide = false
    @State private var confirmQuick = false

    private var packs: [String] {
        var seen = Set<String>(); var out: [String] = []
        for t in library.tests where !t.serial.isEmpty && !t.wasReplay {
            let k = BatteryLibrary.normalise(t.serial)
            if seen.insert(k).inserted { out.append(t.serial) }
        }
        return out
    }
    private var history: [StoredTest] { library.history(forSerial: selected).filter { !$0.wasReplay } }

    var body: some View {
        HStack(alignment: .top, spacing: DS.S.sm) {
            VStack(spacing: DS.S.sm) {
                packList
                if hideGuide { Button(tr("How to use LAB")) { hideGuide = false } }
            }
            .frame(width: 220)
            VStack(spacing: DS.S.sm) {
                if !hideGuide { guide }
                HStack(alignment: .top, spacing: DS.S.sm) {
                    cellsSection
                    packSection
                }
                fleetSection
                LabLogPanel()
            }
        }
        .padding(DS.S.sm)
        .pageBackground()
        .onAppear {
            if !session.info.serial.isEmpty { selected = session.info.serial }
            else if selected.isEmpty || !packs.contains(where: { BatteryLibrary.normalise($0) == BatteryLibrary.normalise(selected) }) { selected = packs.first ?? "" }
        }
    }

    // MARK: Guide

    /// How to use LAB, in three steps, and when each card helps (owner 21 Oct:
    /// "LAB not understandable at all").
    private var guide: some View {
        HStack(alignment: .top, spacing: DS.S.lg) {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("HOW TO USE LAB")).font(.system(size: 10, weight: .bold, design: .monospaced)).kerning(1.4).foregroundStyle(DS.C.accent)
                step(1, tr("Pick a pack on the left. The pack typed on the Bench is picked for you."))
                step(2, tr("Each card answers one question about that pack, in plain words."))
                step(3, tr("No answer yet? Connect the pack and press \"Start quick check\": 2 minutes, not saved as a test."))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("WHEN IS IT USEFUL?")).font(.system(size: 10, weight: .bold, design: .monospaced)).kerning(1.4).foregroundStyle(DS.C.textTertiary)
                Text(tr("A pack came back: \"the Segway stops early\". Cells shows if one cell is weak; Pack shows if the key's bars lie.")).font(DS.F.body).foregroundStyle(DS.C.text).fixedSize(horizontal: false, vertical: true)
                Text(tr("You must fit two packs in one Segway: Fleet shows which packs run out together.")).font(DS.F.body).foregroundStyle(DS.C.text).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(tr("Hide")) { hideGuide = true }
        }
        .padding(DS.S.md)
        .background(RoundedRectangle(cornerRadius: DS.radius).fill(DS.C.accent.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: DS.radius).strokeBorder(DS.C.accent.opacity(0.35)))
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(n)").font(.system(size: 10, weight: .heavy, design: .monospaced)).foregroundStyle(Color.black)
                .frame(width: 16, height: 16).background(Circle().fill(DS.C.accent))
            Text(text).font(DS.F.body).foregroundStyle(DS.C.text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func useWhen(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(DS.C.accent).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Pack list

    private var packList: some View {
        Panel(title: tr("Choose a pack"), plate: "L0", mark: DS.C.markSystem, fills: true, contentFills: true) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(packs, id: \.self) { s in
                        let on = BatteryLibrary.normalise(s) == BatteryLibrary.normalise(selected)
                        Button { selected = s } label: {
                            HStack {
                                Text(s).font(.system(size: 11, weight: on ? .bold : .regular, design: .monospaced))
                                Spacer()
                                if let t = library.history(forSerial: s).last, t.wentStatusRed {
                                    Circle().fill(DS.C.alarm).frame(width: 6, height: 6)
                                }
                            }
                            .foregroundStyle(on ? DS.C.accent : DS.C.text)
                            .padding(.vertical, 3).padding(.horizontal, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: CELLS

    private var cellsSection: some View {
        Panel(title: tr("Cells · which cell is weak?"), plate: "L1", mark: DS.C.markMeasure, fills: true) {
            useWhen(tr("Use it when a Segway stops early or one pack feels weaker: it finds the cell that gives up first."))
            PanelSection(title: tr("How much each cell drops under load")) {
                if let r = quick.result, BatteryLibrary.normalise(r.serial) == BatteryLibrary.normalise(selected) || selected.isEmpty {
                    QuickDropBars(drops: r.dropMilliVolts)
                    Text(QuickCheck.plain(r)).font(DS.F.body).foregroundStyle(DS.C.text)
                    Text(dropSummary(r)).font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
                } else {
                    Text(tr("No quick check of this pack yet. Press \"Start quick check\" on the right. A cell that drops much more than the others is the weak one."))
                        .font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
                }
            }
            Divider()
            PanelSection(title: tr("Cell that ran out first, in each test")) {
                let rows = weakestPerTest
                if rows.isEmpty {
                    Text(tr("No full test of this pack yet.")).font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
                } else {
                    ForEach(rows, id: \.date) { r in
                        RowReading(label: r.date, value: r.text, color: r.points >= 5 ? DS.C.accent : DS.C.text)
                    }
                    if let rep = repeatedWeakest {
                        Text(rep).font(DS.F.micro).foregroundStyle(DS.C.accent)
                    }
                }
            }
        }
    }

    private func dropSummary(_ r: QuickCheck.Result) -> String {
        let d = r.dropMilliVolts
        guard let mx = d.max(), let i = d.firstIndex(of: mx) else { return "" }
        let med = d.sorted()[d.count / 2]
        return String(format: tr("Most cells dropped about %.0f mV. Cell %d dropped the most: %.0f mV. The whole pack dropped %.1f V in %d seconds."),
                      med, i + 1, mx, r.packDropVolts, r.seconds)
    }

    private struct WeakRow { let date: String; let text: String; let points: Double; let cell: Int }

    private var weakestPerTest: [WeakRow] {
        history.compactMap { t in
            // With a CSV: the cell that left the others first (cell behaviour).
            if let b = CellBehaviourStore.behaviour(for: t) {
                if let f = b.order.first {
                    return WeakRow(date: t.dateText, text: String(format: tr("Cell %d, ran out first (%.0f mV under at the end)"), f.index + 1, -f.endMV),
                                   points: f.kind == .fellFirst ? 5 : 3, cell: f.index + 1)
                }
                return WeakRow(date: t.dateText, text: tr("all cells together"), points: 0, cell: 0)
            }
            guard let last = t.minutes.last, last.cellPercents.count == 23 else { return nil }
            let avg = last.cellPercents.reduce(0, +) / 23
            guard let lo = last.cellPercents.min(), let i = last.cellPercents.firstIndex(of: lo) else { return nil }
            return WeakRow(date: t.dateText, text: avg - lo >= 5 ? String(format: tr("Cell %d, clearly lower"), i + 1) : (avg - lo >= 3 ? String(format: tr("Cell %d, a little lower"), i + 1) : String(format: tr("Cell %d, about the same as the others"), i + 1)), points: avg - lo, cell: i + 1)
        }
    }

    private var repeatedWeakest: String? {
        let rows = weakestPerTest.filter { $0.points >= 3 }
        guard rows.count >= 2 else { return nil }
        let counts = Dictionary(grouping: rows, by: \.cell).mapValues(\.count)
        guard let top = counts.max(by: { $0.value < $1.value }), top.value >= 2 else { return nil }
        return String(format: tr("Cell %d was the lowest in %d of %d tests."), top.key, top.value, weakestPerTest.count)
    }

    // MARK: PACK

    private var packSection: some View {
        Panel(title: tr("Pack · can you trust the key?"), plate: "L2", mark: DS.C.markLoad, fills: true) {
            useWhen(tr("Use it when a rider says the key still showed bars but the Segway stopped."))
            PanelSection(title: tr("Key bars compared with real capacity")) {
                if let t = history.last, let k = keyCheck(t) {
                    RowReading(label: tr("Key bars, start → end of test"), value: "\(k.start) → \(k.end)")
                    RowReading(label: tr("Real charge taken out"), value: String(format: tr("%.2f Ah"), t.ahTotal))
                    RowReading(label: tr("One bar lasts"), value: k.perBar.map { String(format: tr("%.2f Ah"), $0) } ?? "—")
                    RowReading(label: tr("On a new pack, one bar lasts"), value: tr("0.65 Ah"))
                    if let per = k.perBar {
                        let pct = (1 - per / 0.65) * 100
                        Text(pct >= 10 ? String(format: tr("Each bar runs out about %.0f %% sooner than on a new pack."), pct)
                                       : tr("Each bar lasts about as long as on a new pack."))
                            .font(DS.F.body).foregroundStyle(pct >= 10 ? DS.C.accent : DS.C.ok)
                    }
                    if let m = k.emptyAt {
                        Text(String(format: tr("The key already showed 0 bars at minute %d of %d."), m, t.minutes.count)).font(DS.F.micro).foregroundStyle(DS.C.accent)
                    }
                    Text(tr("The bars are the pack's own guess. If they run out sooner, the Segway key looks fuller than the pack really is."))
                        .font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
                } else {
                    Text(tr("No full test of this pack yet.")).font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
                }
            }
            Divider()
            PanelSection(title: tr("Quick check · 2 minutes")) {
                Text(quick.status).font(DS.F.body).foregroundStyle(quick.running ? DS.C.accent : DS.C.textSecondary)
                HStack(spacing: DS.S.sm) {
                    Button(quick.running ? tr("Running…") : tr("Start quick check")) { confirmQuick = true }
                        .disabled(quick.running || !quick.canStart(device))
                        .confirmationDialog(tr("Start quick check"), isPresented: $confirmQuick) {
                            Button(tr("Run the load 2 min at 2 A"), role: .destructive) { quick.start(device: device, serial: session.info.serial) }
                            Button(tr("Cancel"), role: .cancel) {}
                        } message: {
                            Text(tr("The load runs for 2 minutes. Cutoff, cell floor and the SS01's own limits still apply."))
                        }
                    if quick.running { Button(tr("Stop")) { quick.abort(device: device) } }
                }
                Text(quick.canStart(device) || quick.running ? tr("Puts a light load on the pack for 2 minutes and shows how much each cell drops. Not saved as a test.")
                     : tr("Connect a pack first. No charge or test may be running."))
                    .font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
            }
        }
    }

    private struct KeyCheck { let start: Int; let end: Int; let perBar: Double?; let emptyAt: Int? }

    private func keyCheck(_ t: StoredTest) -> KeyCheck? {
        let levels = t.minutes.compactMap(\.keyLevel)
        guard let s = levels.first, let e = levels.last else { return nil }
        let per = s > e ? t.ahTotal / Double(s - e) : nil
        let empty = t.minutes.first { ($0.keyLevel ?? 1) == 0 }?.minute
        return KeyCheck(start: s, end: e, perBar: per, emptyAt: empty.flatMap { $0 < t.minutes.count - 2 ? $0 : nil })
    }

    // MARK: FLEET

    private var latest: [StoredTest] {
        packs.compactMap { library.history(forSerial: $0).last(where: { !$0.wasReplay }) }
    }

    private var fleetSection: some View {
        Panel(title: tr("Fleet · all packs"), plate: "L3", mark: DS.C.markRecord, fills: true) {
            useWhen(tr("Use it when you put two packs into one Segway, or to see which packs had a problem."))
            HStack(alignment: .top, spacing: DS.S.lg) {
                PanelSection(title: tr("Packs that go well together in one Segway")) {
                    let pairs = pairsList
                    if pairs.isEmpty { Text(tr("Needs at least two tested packs without a fault.")).font(DS.F.micro).foregroundStyle(DS.C.textTertiary) }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(pairs.enumerated()), id: \.offset) { _, p in
                                HStack {
                                    Text("\(p.0.serial) + \(p.1.serial)").font(.system(size: 11, design: .monospaced))
                                    Spacer()
                                    Text(String(format: tr("%.2f and %.2f Ah · %@"), p.0.ahTotal, p.1.ahTotal, abs(p.0.ahTotal - p.1.ahTotal) <= 0.1 ? tr("almost the same") : (abs(p.0.ahTotal - p.1.ahTotal) <= 0.3 ? tr("close") : tr("far apart"))))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(abs(p.0.ahTotal - p.1.ahTotal) > 0.3 ? DS.C.accent : DS.C.textSecondary)
                                }
                            }
                        }
                    }
                    Text(tr("From each pack's last test. Two packs with the same capacity run out together, so the Segway does not stop early."))
                        .font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                PanelSection(title: tr("Packs with a problem")) {
                    let faults = latest.filter(\.wentStatusRed)
                    if faults.isEmpty { Text(tr("No pack reported a problem in its last test.")).font(DS.F.micro).foregroundStyle(DS.C.textTertiary) }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(faults) { t in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(t.serial).font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    Text(t.customer.isEmpty ? "—" : t.customer).font(DS.F.micro).foregroundStyle(DS.C.textSecondary)
                                    Spacer()
                                    Text(faultText(t)).font(.system(size: 11)).foregroundStyle(DS.C.alarm)
                                        .help((t.bmsFaults ?? []).joined(separator: ", "))
                                }
                            }
                        }
                    }
                    if !faults.isEmpty {
                        let byOwner = Dictionary(grouping: faults) { $0.customer.isEmpty ? "unknown" : $0.customer }
                        Text(tr("Problems per owner: ") + byOwner.map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: " · "))
                            .font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private var pairsList: [(StoredTest, StoredTest)] {
        let ok = latest.filter { !$0.wentStatusRed && $0.ahTotal > 0.5 }.sorted { $0.ahTotal > $1.ahTotal }
        var out: [(StoredTest, StoredTest)] = []
        var i = 0
        while i + 1 < ok.count { out.append((ok[i], ok[i + 1])); i += 2 }
        return out
    }

    private func faultText(_ t: StoredTest) -> String {
        var p: [String] = []
        p.append(tr("pack reports a fault"))
        if let s = t.tempSensorsNotValid, !s.isEmpty { p.append("\(s.count) of 4 temperature sensors not working") }
        if t.redAtStart == true { p.append(tr("already red before the test")) }
        return p.joined(separator: " · ")
    }
}

/// Bars for 23 cell drops in mV, the largest in orange.
struct QuickDropBars: View {
    let drops: [Double]
    var body: some View {
        let mx = max(drops.max() ?? 1, 40)
        let med = drops.sorted()[drops.count / 2]
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(drops.enumerated()), id: \.offset) { i, d in
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(d >= med + 40 ? DS.C.accent : DS.C.ok.opacity(0.75))
                        .frame(height: max(2, CGFloat(d / mx) * 70))
                    Text("\(i + 1)").font(.system(size: 7, design: .monospaced)).foregroundStyle(DS.C.textTertiary)
                }
                .frame(maxWidth: .infinity)
                .help(String(format: "C%02d %.0f mV", i + 1, d))
            }
        }
        .frame(height: 86)
    }
}

/// The 2-minute quick check: cells at rest, the load on for two minutes,
/// cells under load, the load off. Uses the normal discharge commands, so
/// every safety stop (cutoff, cell floor, status red) still applies. A run
/// under ten minutes is never archived as a test.
@MainActor
final class QuickCheck: ObservableObject {
    static let shared = QuickCheck()
    struct Result: Codable { let serial: String; let at: Date; let seconds: Int; let rest: [Double]; let load: [Double]; let packDropVolts: Double
        var dropMilliVolts: [Double] { zip(rest, load).map { max(0, ($0 - $1) * 1000) } }
    }
    @Published private(set) var running = false
    @Published private(set) var status = tr("Ready.")
    @Published private(set) var result: Result?
    @Published private(set) var elapsed = 0
    private var task: Task<Void, Never>?
    static let seconds = 120

    /// Saved checks of one pack, newest first (~/Documents/SL-SS Mac/Lab).
    nonisolated static func load(serial: String) -> [Result] {
        let dir = BatteryLibrary.folder.deletingLastPathComponent().appendingPathComponent("Lab", isDirectory: true)
        let key = BatteryLibrary.normalise(serial)
        guard !key.isEmpty, let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return urls.filter { $0.lastPathComponent.hasPrefix("quick_") && $0.pathExtension == "json" }
            .compactMap { try? dec.decode(Result.self, from: Data(contentsOf: $0)) }
            .filter { BatteryLibrary.normalise($0.serial) == key }
            .sorted { $0.at > $1.at }
    }

    nonisolated static func dateText(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "dd.MM.yyyy HH:mm"; return f.string(from: d)
    }

    /// One plain sentence for people, measurements only.
    static func plain(_ r: Result) -> String {
        let d = r.dropMilliVolts
        guard d.count == 23, let mx = d.max(), let i = d.firstIndex(of: mx) else { return "" }
        let med = d.sorted()[11]
        let out = d.enumerated().filter { $0.element >= med + 40 }.map { "\($0.offset + 1)" }
        if out.isEmpty {
            return String(format: tr("All 23 cells dropped about the same (around %.0f mV). No cell stands out."), med)
        }
        return String(format: tr("Most cells dropped about %.0f mV. Cell %@ dropped clearly more (cell %d: %.0f mV)."), med, out.joined(separator: ", "), i + 1, mx)
    }

    func canStart(_ d: DeviceController) -> Bool {
        d.link.isConnected && !d.isDischarging && d.r1?.chargerEngaged != true && (d.r2?.cellsVolts.count ?? 0) == 23
    }

    func start(device d: DeviceController, serial: String) {
        guard canStart(d), let rest = d.r2 else { return }
        running = true
        elapsed = 0
        let restCells = rest.cellsVolts, restPack = rest.packVoltage
        task = Task { [weak self] in
            guard let self else { return }
            d.run(.dischargeStart)
            let t0 = Date()
            var last = d.r2Cycle
            var load: SLSSProtocol.R2Reading?
            while Date().timeIntervalSince(t0) < Double(Self.seconds) {
                if Task.isCancelled { break }
                let el = Int(Date().timeIntervalSince(t0))
                self.elapsed = el
                self.status = String(format: tr("Load on · %d / %d s"), el, Self.seconds)
                if el % 20 == 0 { d.requestCellRead() }
                if d.r2Cycle != last, el > 15, let r = d.r2, r.cellsVolts.count == 23 { load = r; last = d.r2Cycle }
                if !d.isDischarging && el > 5 {
                    self.status = tr("Load stopped early (safety stop).")
                    Telemetry.shared.recordStop("quick check", reason: "load went off by itself after \(el) s")
                    break
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if Task.isCancelled { return }   // abort() already stopped the load and set the status
            Telemetry.shared.recordStop("quick check", reason: "check finished after \(Int(Date().timeIntervalSince(t0))) s")
            d.run(.dischargeStop)
            if let l = load {
                self.result = Result(serial: serial, at: Date(), seconds: Int(Date().timeIntervalSince(t0)),
                                     rest: restCells, load: l.cellsVolts, packDropVolts: restPack - l.packVoltage)
                self.save()
                self.status = "Done. Load off."
            } else if !self.status.hasPrefix("Load stopped") {
                self.status = "No cell reading under load. Load off."
            }
            self.running = false
        }
    }

    func abort(device d: DeviceController) {
        Telemetry.shared.recordStop("quick check", reason: "stopped by hand after \(elapsed) s")
        task?.cancel()
        d.run(.dischargeStop)
        status = "Stopped by hand. Load off."
        running = false
    }

    private func save() {
        guard let r = result else { return }
        let dir = BatteryLibrary.folder.deletingLastPathComponent().appendingPathComponent("Lab", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd_HHmmss"
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = .prettyPrinted
        if let data = try? enc.encode(r) {
            try? data.write(to: dir.appendingPathComponent("quick_\(BatteryLibrary.safe(r.serial.isEmpty ? "unknown" : r.serial))_\(f.string(from: r.at)).json"))
        }
    }
}
