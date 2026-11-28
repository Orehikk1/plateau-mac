import SwiftUI

/// Plateau 2.0: the Pack room.
///
/// One card per pack, its passport, and what the fleet as a whole says. The
/// raw list with serial assignment and timelapse stays in the Workshop
/// (Library page); this room is for deciding what to do with a pack.
struct PackScreen: View {
    @ObservedObject private var library = BatteryLibrary.shared
    // Kept across rooms and launches (owner 21 Oct: Pack forgot the last choice).
    @AppStorage("pack.selected") private var selected: String?
    @State private var search = ""
    @AppStorage("pack.sort") private var sort: Sort = .ah
    /// Tap the chosen sort again to flip it (newest/oldest, most/least Ah).
    @AppStorage("pack.ascending") private var ascending = false
    @State private var noteDraft = ""
    @State private var cellsYearDraft = ""
    @State private var cellsKindDraft = "full"
    @State private var ownerDraft = ""
    @State private var showUnsorted = false
    @State private var assignDraft = ""
    @State private var playbackTest: StoredTest?
    @State private var showPairs = false

    enum Sort: String, CaseIterable { case ah = "Ah", date = "Date", year = "Label" }

    var body: some View {
        VStack(spacing: P.gap) {
            fleetStrip
            HStack(alignment: .top, spacing: P.gap) {
                packList.frame(width: 360)
                if showUnsorted {
                    unsortedPanel
                } else if let pack = current {
                    passport(pack)
                } else {
                    Text(tr("No tests yet. Finish a test on the Bench and it appears here."))
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(P.mute)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .padding(P.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(P.body)
        .onAppear {
            library.reload()
            // Verification hook, same convention as -screen: write the first
            // pack's report on launch.  open … --args -screen pack -report 1
            let want = UserDefaults.standard.string(forKey: "report") ?? ""
            if !want.isEmpty, let p = allPacks.first(where: { $0.serial == want }) ?? (want == "1" ? current : nil) {
                _ = PackReport.save(tests: p.tests, grade: p.grade.rawValue)
            }
            if let sel = UserDefaults.standard.string(forKey: "select"), !sel.isEmpty { selected = sel }
            // Dev: -timelapse <serial> opens that pack's last run as a timelapse.
            if let tl = UserDefaults.standard.string(forKey: "timelapse"), let p = allPacks.first(where: { $0.serial == tl }) {
                playbackTest = p.latest
            }
            let lab = UserDefaults.standard.string(forKey: "label") ?? ""
            if !lab.isEmpty, let p = allPacks.first(where: { $0.serial == lab }) {
                _ = PackLabel.save(test: p.latest, grade: p.grade.rawValue, style: .qr)
            }
        }
        .sheet(item: $playbackTest) { t in PlaybackView(test: t) }
        .sheet(isPresented: $showPairs) { PairingSheet(packs: allPacks) }
    }

    /// Runs saved before a serial was typed (moved here from the old Library).
    private var unsorted: [StoredTest] {
        library.tests.filter { !$0.wasReplay && ($0.serial.isEmpty || $0.serial == BatteryLibrary.noSerialLabel) }
    }

    // MARK: Data

    struct Pack: Identifiable {
        let serial: String
        let tests: [StoredTest]          // oldest first
        var id: String { serial }
        var latest: StoredTest { tests.last! }
        var ah: Double { latest.ahTotal }
        var percent: Double { latest.ahTotal / max(0.1, latest.referenceCapacityAh) * 100 }
        var grade: Grade { Grade(percent: percent) }
        var daysSinceTest: Int { Int(Date().timeIntervalSince(latest.startedAt) / 86400) }
        var retestDue: Bool { daysSinceTest > 365 }
    }

    /// Bands of measured capacity against a new pack's 5.2 Ah. A label for a
    /// number, not a verdict on the pack.
    enum Grade: String {
        case a = "A", b = "B", c = "C", d = "D"
        init(percent: Double) {
            switch percent {
            case 90...: self = .a
            case 75..<90: self = .b
            case 60..<75: self = .c
            default: self = .d
            }
        }
        /// Descriptions only. Plateau reports what it measured and never
        /// tells anyone what to do with a pack (owner's rule, 2026-10-19).
        var meaning: String {
            switch self {
            case .a: return "90 %+ of 5.2 Ah · est. 34+ km i2 / 16+ km x2"
            case .b: return "75-90 % · est. 28-34 km i2 / 13-16 km x2"
            case .c: return "60-75 % · est. 23-28 km i2 / 11-13 km x2"
            case .d: return "under 60 % · est. under 23 km i2 / 11 km x2"
            }
        }
        var tone: Color {
            switch self {
            case .a: return Color(red: 0.24, green: 0.84, blue: 0.55)
            case .b: return P.dot
            case .c: return P.orange
            case .d: return P.alarm
            }
        }
    }

    private var allPacks: [Pack] {
        library.packs
            .filter { $0.serial != BatteryLibrary.noSerialLabel && !$0.tests.isEmpty }
            // Replay runs are playback of recorded data, not a battery.
            .map { Pack(serial: $0.serial, tests: $0.tests.filter { !$0.wasReplay }.sorted { $0.startedAt < $1.startedAt }) }
            .filter { !$0.tests.isEmpty }
    }

    private var packs: [Pack] {
        let key = BatteryLibrary.normalise(search)
        let list = allPacks.filter { key.isEmpty || BatteryLibrary.normalise($0.serial).contains(key) }
        let out: [Pack]
        switch sort {
        case .ah: out = list.sorted { $0.ah > $1.ah }
        case .date: out = list.sorted { $0.latest.startedAt > $1.latest.startedAt }
        case .year: out = list.sorted { ($0.latest.packYear ?? 0) > ($1.latest.packYear ?? 0) }
        }
        return ascending ? out.reversed() : out
    }

    private var current: Pack? {
        if let s = selected, let p = allPacks.first(where: { $0.serial == s }) { return p }
        return packs.first
    }

    // MARK: Fleet strip

    private var fleetStrip: some View {
        let all = allPacks
        let counts = Dictionary(grouping: all, by: { $0.grade }).mapValues(\.count)
        let ahs = all.map(\.ah).sorted()
        let median = ahs.isEmpty ? 0 : ahs[ahs.count / 2]
        let due = all.filter(\.retestDue).count
        return HStack(spacing: 22) {
            fleetStat("\(all.count)", tr("packs"))
            fleetStat(String(format: "%.2f Ah", median), "median")
            ForEach([Grade.a, .b, .c, .d], id: \.rawValue) { g in
                HStack(spacing: 6) {
                    gradeChip(g)
                    Text("\(counts[g] ?? 0)").font(.system(size: 18, weight: .semibold, design: .monospaced)).foregroundStyle(P.dot)
                }
            }
            Spacer()
            Button { showPairs = true } label: {
                Label(tr("Pair the fleet"), systemImage: "link")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(P.dot).clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            if due > 0 {
                Text("\(due) last tested over a year ago")
                    .font(.system(size: 11, weight: .bold, design: .monospaced)).kerning(1)
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(P.orange).clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 14)
        .background(P.display)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func fleetStat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(l.uppercased()).font(.system(size: 9, weight: .medium, design: .monospaced)).kerning(1.4).foregroundStyle(P.dim)
            Text(v).font(.system(size: 18, weight: .semibold, design: .monospaced)).foregroundStyle(P.dot)
        }
    }

    private func gradeChip(_ g: Grade, size: CGFloat = 12) -> some View {
        Text(g.rawValue)
            .font(.system(size: size, weight: .heavy, design: .monospaced))
            .foregroundStyle(Color.black)
            .frame(width: size * 1.9, height: size * 1.9)
            .background(g.tone)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.35))
    }

    // MARK: List

    private var packList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField(tr("search serial"), text: $search).textFieldStyle(.roundedBorder)
                HStack(spacing: 2) {
                    ForEach(Sort.allCases, id: \.self) { o in
                        let on = sort == o
                        Button {
                            if on { ascending.toggle() } else { sort = o; ascending = false }
                        } label: {
                            HStack(spacing: 3) {
                                Text(o.rawValue)
                                if on { Image(systemName: ascending ? "arrow.up" : "arrow.down").font(.system(size: 9, weight: .bold)) }
                            }
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(on ? Color.black : P.ink)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(on ? P.orange : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(on ? "Tap again to reverse" : "Sort by \(o.rawValue)")
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    if !unsorted.isEmpty {
                        Button { showUnsorted = true; selected = nil } label: {
                            HStack {
                                Text("?").font(.system(size: 12, weight: .heavy, design: .monospaced))
                                    .frame(width: 23, height: 23).background(P.dim).clipShape(RoundedRectangle(cornerRadius: 4))
                                Text("\(unsorted.count) run\(unsorted.count == 1 ? "" : "s") without serial")
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                Spacer()
                            }
                            .foregroundStyle(showUnsorted ? Color.black : P.ink)
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(showUnsorted ? P.orange.opacity(0.9) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(packs) { p in packRow(p) }
                }
            }
        }
        .padding(14)
        .background(P.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(P.line))
    }

    private func packRow(_ p: Pack) -> some View {
        let on = !showUnsorted && current?.serial == p.serial
        return Button { selected = p.serial; showUnsorted = false; noteDraft = p.latest.notes } label: {
            HStack(spacing: 10) {
                gradeChip(p.grade)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.serial).font(.system(size: 14, weight: .semibold, design: .monospaced))
                    Text([p.latest.customer.isEmpty ? nil : p.latest.customer, p.latest.packYear.map { String(format: tr("label %d"), $0) }, p.latest.cellsReplacedYear.map { String(format: tr("cells %d"), $0) },
                          p.latest.dateText.components(separatedBy: " ").first].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced)).foregroundStyle(on ? Color.black.opacity(0.7) : P.ink.opacity(0.62))
                        .lineLimit(1)
                }
                Spacer()
                if p.retestDue { Circle().fill(on ? Color.black.opacity(0.7) : P.orange).frame(width: 7, height: 7).help("Last test over a year ago") }
                Text(String(format: "%.2f", p.ah)).font(.system(size: 16, weight: .semibold, design: .monospaced))
            }
            .foregroundStyle(on ? Color.black : P.ink)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(on ? P.orange.opacity(0.9) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pack \(p.serial)")
    }

    // MARK: Passport

    private func passport(_ p: Pack) -> some View {
        let t = p.latest
        return ScrollViewReader { proxy in ScrollView {
            VStack(alignment: .leading, spacing: P.gap) {
                // Display: serial, grade, numbers
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tr("PACK PASSPORT")).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.dim)
                            Text(p.serial).font(.system(size: 40, weight: .semibold, design: .monospaced)).foregroundStyle(P.dot)
                            HStack(spacing: 6) {
                                Text(identityLine(t)).font(.system(size: 12, design: .monospaced)).foregroundStyle(P.dim)
                                InfoTip(tr("Label year = the case, not the cells (refurbished packs keep their old label). Rev = the pack's BMS software revision: later letters are newer (AB, AC, AF … AJ). Plateau is made for the LiFePO4 packs (92 cells, 23 in series, 2005–2018). The Li-ion Extended Range packs (2019 on) have other cell voltages; their results here are not valid."))
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 6) {
                            gradeChip(p.grade, size: 30)
                            Text(tr("band")).font(.system(size: 9, weight: .bold, design: .monospaced)).kerning(1.4).foregroundStyle(P.dim)
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(String(format: "%.2f", t.ahTotal)).font(.system(size: 84, weight: .semibold, design: .monospaced)).kerning(-3).foregroundStyle(P.dot)
                        Text(tr("Ah")).font(.system(size: 28, design: .monospaced)).foregroundStyle(P.dim)
                        Spacer()
                        Text(String(format: "%.0f %%", p.percent)).font(.system(size: 34, weight: .semibold, design: .monospaced)).foregroundStyle(p.grade.tone)
                    }
                    HStack(spacing: 28) {
                        stat(tr("ENERGY"), String(format: "%.0f Wh", t.wattHours))
                        stat(tr("WEAKEST"), t.minCellVolts.map { String(format: "%.2f V", $0) } ?? "—")
                        stat(tr("SPREAD"), t.cellSpreadVolts.map { String(format: "%.2f V", $0) } ?? "—")
                        stat(tr("CUTOFF"), cutoffText(t))
                        if !t.isBalance68 { stat(tr("BALANCE 68"), balance68Text(t)) }
                        stat(tr("TESTED"), String(format: tr("%d d ago"), p.daysSinceTest))
                    }
                }
                .padding(24)
                .background(ZStack { P.display; CapacityDots(percent: p.percent, tone: p.grade.tone) })
                .clipShape(RoundedRectangle(cornerRadius: 16))

                newVsThis(p)
                findingsCard(p)
                if let b = CellBehaviourStore.behaviour(for: t) { behaviourCard(b, p).id("behaviour") }
                HStack(spacing: 10) {
                    Button {
                        if let url = PackReport.save(tests: p.tests, grade: p.grade.rawValue) {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Label(tr("PDF report"), systemImage: "doc.richtext")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(P.orange).foregroundStyle(Color.black)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    Text(tr("Result, conditions, chart, observations and history on one A4 page, for sending to a repairer."))
                        .font(.system(size: 11)).foregroundStyle(P.mute)
                    Spacer()
                }
                // The cell behaviour card shows the same and more; the old chart stays for runs without a CSV.
                if !t.minutes.isEmpty, CellBehaviourStore.behaviour(for: t) == nil { runCard(t) }
                // Sticker, details and history side by side (owner, 19 Oct).
                HStack(alignment: .top, spacing: P.gap) {
                    labelCard(p).frame(maxWidth: 300)
                    VStack(spacing: P.gap) { cellsCard(p); chargesCard(p) }
                    VStack(spacing: P.gap) { historyCard(p); quickChecksCard(p) }
                }
                .fixedSize(horizontal: false, vertical: true)
                pairCard(p)
                notesCard(t)
                disclaimer
            }
        }
        // Dev: -scrollTo behaviour, for snapshots of the cell behaviour card.
        .onAppear {
            if UserDefaults.standard.string(forKey: "scrollTo") == "behaviour" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { proxy.scrollTo("behaviour", anchor: .top) }
            }
        }
        }
    }

    /// Plain comparison with a new pack (owner, 19 Oct): new gives X Ah and
    /// Y km, this one gives A Ah and B km, so Z % less.
    private func newVsThis(_ p: Pack) -> some View {
        let ref = p.latest.referenceCapacityAh
        let ah = p.latest.ahTotal
        let kmNew = Int((38.0).rounded()), kmThis = Int((ah * 38 / 5.2).rounded())
        let drop = max(0, (1 - ah / ref) * 100)
        return HStack(spacing: 0) {
            cell(tr("NEW PACK"), String(format: "%.1f Ah", ref), "\(kmNew) km")
            Text("→").font(.system(size: 20, design: .monospaced)).foregroundStyle(P.mute).padding(.horizontal, 16)
            cell(tr("THIS PACK"), String(format: "%.2f Ah", ah), "\(kmThis) km")
            Text("=").font(.system(size: 20, design: .monospaced)).foregroundStyle(P.mute).padding(.horizontal, 16)
            cell(tr("DROP"), ah >= ref ? tr("none") : String(format: "−%.0f %%", drop), ah >= ref ? "" : "−\(kmNew - kmThis) km", accent: true)
            Spacer()
            Text(tr("i2, Segway's 38 km at 5.2 Ah; real range is lower with hills, cold and load."))
                .font(.system(size: 10)).foregroundStyle(P.mute).frame(maxWidth: 220, alignment: .trailing)
        }
        .padding(16)
        .background(P.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(P.line))
    }

    private func cell(_ l: String, _ big: String, _ small: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(l).font(.system(size: 9, weight: .bold, design: .monospaced)).kerning(1.4).foregroundStyle(P.mute)
            Text(big).font(.system(size: 22, weight: .semibold, design: .monospaced)).foregroundStyle(accent ? P.orange : P.ink)
            Text(small).font(.system(size: 12, design: .monospaced)).foregroundStyle(P.mute)
        }
    }

    private func identityLine(_ t: StoredTest) -> String {
        var parts: [String] = []
        if !t.customer.isEmpty { parts.append(String(format: tr("owner %@"), t.customer)) }
        if let y = t.packYear { parts.append(String(format: tr("label %d"), y)) }
        if let c = t.cellsReplacedYear {
            parts.append(String(format: tr("cells replaced %d"), c) + (t.cellsReplacedKind.map { " (\(tr($0)))" } ?? ""))
        } else {

        }
        if !t.revision.isEmpty { parts.append(String(format: tr("rev %@"), t.revision)) }
        parts.append(String(format: tr("tested %@"), t.dateText))
        if t.isImported { parts.append(tr("original program")) }
        return parts.joined(separator: " · ")
    }

    /// Runs from the original stop at "68" on its own scale (a real 68 V);
    /// this app's at a real 60 V. Said on the card so two numbers are never
    /// compared blind. The difference is about 0.07 Ah.
    private func cutoffText(_ t: StoredTest) -> String {
        if t.isImported { return String(format: "%.0f orig.", t.cutoffVolts) }
        return t.isBalance68 ? "Balance 68" : String(format: "%.0f V real", t.cutoffVolts)
    }

    /// The community's figure. A run that stopped at Balance 68 is the figure
    /// itself; a run to a real 60 V is about 0.07 Ah short of it (measured on
    /// the same pack, 2026-10-18), shown as an estimate.
    private func balance68Text(_ t: StoredTest) -> String {
        if t.isBalance68 { return String(format: "%.2f Ah", t.ahTotal) }
        return t.ahToBalance68.map { String(format: "%.2f Ah", $0) } ?? "—"
    }

    private func stat(_ l: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(l).font(.system(size: 9, weight: .medium, design: .monospaced)).kerning(1.4).foregroundStyle(P.dim)
            Text(v).font(.system(size: 15, weight: .medium, design: .monospaced)).foregroundStyle(P.dot).lineLimit(1)
        }
    }

    // MARK: Cards

    /// The pack's last test in plain measurements (IDEAS N5): a headline, the
    /// 23 cells as they ended the test, and the same numbered observations the
    /// PDF prints. States what was measured, never what to do.
    private func findingsCard(_ p: Pack) -> some View {
        let t = p.latest
        let obs = PackReport(tests: p.tests, grade: p.grade.rawValue).observations
        let end = t.minutes.last?.cellPercents ?? []
        let avg = end.isEmpty ? 0 : end.reduce(0, +) / Double(end.count)
        let behind = end.enumerated().filter { avg - $0.element >= 3 }.sorted { $0.element < $1.element }
        let b = CellBehaviourStore.behaviour(for: t)
        let headline: (String, Color) = {
            if t.wentStatusRed { return (tr("BMS REPORTED A FAULT DURING THE TEST"), P.alarm) }
            if end.isEmpty { return (tr("RESULT FROM THE ORIGINAL PROGRAM · NO CELL DATA"), P.mute) }
            if let b {
                if let first = b.order.first {
                    return (String(format: tr("%@ LEFT THE OTHER CELLS FIRST"), first.name), first.kind == .fellFirst ? P.alarm : P.orange)
                }
                if !b.high.isEmpty {
                    return (String(format: tr("%@ STAYED ABOVE THE OTHER CELLS"), b.high.prefix(3).map { $0.name }.joined(separator: ", ")), P.high)
                }
                return (tr("ALL 23 CELLS STAYED TOGETHER TO THE END"), DS.C.ok)
            }
            if behind.isEmpty { return (tr("ALL 23 CELLS STAYED TOGETHER TO THE END"), DS.C.ok) }
            let names = behind.prefix(3).map { String(format: "C%02d", $0.offset + 1) }.joined(separator: ", ")
            return (String(format: tr("%@ ENDED BELOW THE OTHER CELLS"), names), P.orange)
        }()
        return card(tr("FINDINGS · LAST TEST")) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Circle().fill(headline.1).frame(width: 10, height: 10).shadow(color: headline.1.opacity(0.7), radius: 5)
                    Text(headline.0).font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundStyle(headline.1)
                }
                if !end.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            ForEach(Array(end.enumerated()), id: \.offset) { i, v in
                                let d = avg - v
                                let c: Color = b.map { $0.cells.count > i ? $0.cells[i].kind.color(ok: DS.C.ok.opacity(0.75), orange: P.orange, alarm: P.alarm, high: P.high) : P.mute }
                                    ?? (d >= 5 ? P.alarm : (d >= 3 ? P.orange : DS.C.ok.opacity(0.75)))
                                VStack(spacing: 3) {
                                    RoundedRectangle(cornerRadius: 3).fill(c)
                                        .frame(height: 30)
                                        .shadow(color: d >= 3 ? c.opacity(0.6) : .clear, radius: 4)
                                    Text("\(i + 1)").font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(P.mute)
                                }
                                .frame(maxWidth: .infinity)
                                .help(b.flatMap { $0.cells.count > i ? $0.cells[i] : nil }.map { String(format: "%@  %.3f V, %+.0f mV against the median", $0.name, $0.endVolts, $0.endMV) }
                                      ?? String(format: "C%02d  %.0f points %@ the average", i + 1, abs(d), d >= 0 ? "under" : "over"))
                            }
                        }
                        Text(b != nil ? tr("cells at the end of the test · green = with the others, orange = 40+ mV under the median, red = 100+ mV under, blue = 30+ mV over")
                                      : tr("cells at the end of the test · green = with the others, orange = 3+ points under the average, red = 5+"))
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(P.mute)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(obs.enumerated()), id: \.offset) { i, o in
                        HStack(alignment: .top, spacing: 10) {
                            Text(String(format: "%02d", i + 1)).font(.system(size: 10, weight: .heavy, design: .monospaced))
                                .foregroundStyle(P.card).padding(.horizontal, 5).padding(.vertical, 1)
                                .background(P.ink, in: RoundedRectangle(cornerRadius: 3))
                            Text(o).font(.system(size: 12.5)).foregroundStyle(P.ink).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    /// Every cell against the median over the whole run (owner, 21 Oct): which
    /// cell left the others first, which stayed high, and the end value of
    /// each. Read from the test's CSV.
    private func behaviourCard(_ b: CellBehaviour, _ p: Pack) -> some View {
        let earlier: [(date: String, b: CellBehaviour)] = p.tests.dropLast().compactMap { h in
            CellBehaviourStore.behaviour(for: h).map { (h.dateText, $0) }
        }
        let headCol: Color = b.order.first.map { $0.kind == .fellFirst ? P.alarm : P.orange } ?? (b.high.isEmpty ? DS.C.ok : P.high)
        return card(tr("CELL BEHAVIOUR · LAST TEST")) {
            VStack(alignment: .leading, spacing: 12) {
                // In plain words first, numbers after (owner, 21 Oct).
                Text(b.plainHeadline).font(.system(size: 17, weight: .semibold)).foregroundStyle(headCol)
                if let r = b.repeatLine(earlier: earlier) {
                    Text(r).font(.system(size: 12.5)).foregroundStyle(P.ink)
                }
                HStack(alignment: .top, spacing: 10) {
                    plainBox(P.orange, tr(CellBehaviour.plainRed))
                    plainBox(P.high, tr(CellBehaviour.plainBlue))
                    plainBox(P.mute, tr(CellBehaviour.plainGrey))
                }
                HStack(alignment: .top, spacing: 8) {
                    Text(tr("Each line is one cell against the median of the 23 at the same moment, over the whole run."))
                        .font(.system(size: 11)).foregroundStyle(P.mute)
                    InfoTip(tr(CellBehaviour.howToRead))
                    Spacer()
                }
                CellDeviationChart(b: b, ink: P.ink, faint: P.mute, orange: P.orange, alarm: P.alarm, high: P.high, labelSize: 10)
                    .frame(height: 220)
                HStack(spacing: 16) {
                    legend(P.mute, tr("with the others")); legend(P.orange, tr("40+ mV under at the end"))
                    legend(P.alarm, tr("100+ mV under")); legend(P.high, tr("30+ mV over"))
                    Spacer()
                    Text(String(format: tr("x = Ah, 0 to %.2f"), b.endAh)).font(.system(size: 10, design: .monospaced)).foregroundStyle(P.mute)
                }
                // End value of every cell, mV against the median, and the order
                // in which cells left the others.
                HStack(spacing: 4) {
                    ForEach(b.cells) { c in
                        BehaviourCellChip(c: c, rank: b.order.firstIndex(where: { $0.index == c.index }))
                    }
                }
                Text(tr("mV against the median at the end of the test · #1 = the cell that left the others first"))
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(P.mute)
            }
        }
    }

    private func plainBox(_ c: Color, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 4)
            Text(text).font(.system(size: 11.5)).foregroundStyle(P.ink).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(c.opacity(0.08)))
    }

    /// Weakest and average cell, minute by minute: where the two lines part is
    /// where one cell starts to give out.
    private func runCard(_ t: StoredTest) -> some View {
        card(tr("THIS RUN · WEAKEST CELL AGAINST THE AVERAGE")) {
            Canvas { ctx, size in
                let m = t.minutes
                guard m.count > 1 else { return }
                let mins = m.map { $0.cellPercents.min() ?? 0 }
                let avgs = m.map { $0.cellPercents.isEmpty ? 0 : $0.cellPercents.reduce(0, +) / Double($0.cellPercents.count) }
                let lo = (mins.min() ?? 0) - 2, hi = (avgs.max() ?? 100) + 2
                func pt(_ i: Int, _ v: Double) -> CGPoint {
                    CGPoint(x: Double(i) / Double(m.count - 1) * size.width, y: size.height - (v - lo) / max(1, hi - lo) * size.height)
                }
                for (vals, col, w) in [(avgs, P.ink, 2.0), (mins, P.orange, 2.5)] {
                    var path = Path(); path.move(to: pt(0, vals[0]))
                    for i in 1..<vals.count { path.addLine(to: pt(i, vals[i])) }
                    ctx.stroke(path, with: .color(col), lineWidth: w)
                }
            }
            .frame(height: 140)
            HStack(spacing: 16) {
                legend(P.ink, tr("average cell"))
                legend(P.orange, tr("weakest cell"))
                Spacer()
                Text("\(t.minutes.count) min").font(.system(size: 10, design: .monospaced)).foregroundStyle(P.mute)
            }
        }
    }

    private func historyCard(_ p: Pack) -> some View {
        card(tr("HISTORY OF THIS PACK")) {
            if p.tests.count < 2 {
                Text(tr("One test so far."))
                    .font(.system(size: 12)).foregroundStyle(P.mute)
            }
            ForEach(p.tests.reversed(), id: \.id) { t in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(t.dateText).font(.system(size: 12, design: .monospaced))
                        Spacer()
                        Text(String(format: "%.2f Ah", t.ahTotal)).font(.system(size: 12, weight: .semibold, design: .monospaced))
                    }
                    HStack {
                        Text("\(String(format: "%.0f Wh", t.wattHours)) · \(cutoffText(t))").font(.system(size: 11, design: .monospaced)).foregroundStyle(P.mute)
                        Spacer()
                        if !t.minutes.isEmpty {
                            Button { playbackTest = t } label: { Label(tr("Timelapse"), systemImage: "play.fill").font(.system(size: 11)) }
                        }
                    }
                }
                .foregroundStyle(P.ink)
            }
            // A rate needs time between the tests; runs on the same day only
            // show repeatability.
            if p.tests.count >= 2, let first = p.tests.first {
                let change = p.latest.ahTotal - first.ahTotal
                let days = p.latest.startedAt.timeIntervalSince(first.startedAt) / 86400
                if days >= 60 {
                    Text(String(format: "Measured change: %+.2f Ah over %.1f years (%+.2f Ah a year).", change, days / 365.25, change / (days / 365.25)))
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(change < 0 ? P.orange : P.ink)
                } else {
                    Text(String(format: "Tests %.0f days apart: they differ by %.2f Ah (repeatability, not ageing).", days, abs(change)))
                        .font(.system(size: 12)).foregroundStyle(P.mute)
                }
            }
        }
    }

    private func chargesCard(_ p: Pack) -> some View {
        let list = ChargeTracker.load(serial: p.serial)
        return card(tr("CHARGES OF THIS PACK")) {
            if list.isEmpty {
                Text(tr("No charge recorded yet. Charges are saved from 19 Oct 2026 on, with the serial typed on the Bench."))
                    .font(.system(size: 12)).foregroundStyle(P.mute)
            }
            ForEach(list.prefix(8)) { c in
                HStack {
                    Text(c.dateText).font(.system(size: 12, design: .monospaced))
                    Text(c.mode == "2A" ? "2 A" : "0.6 A").font(.system(size: 11, design: .monospaced)).foregroundStyle(P.mute)
                    Spacer()
                    Text(c.durationText).font(.system(size: 12, weight: .semibold, design: .monospaced))
                    Text(c.endVolts.map { String(format: "%.1f V", $0) } ?? "--").font(.system(size: 12, design: .monospaced)).frame(width: 64, alignment: .trailing)
                    Text(c.endedFull ? "full" : "stopped").font(.system(size: 11, design: .monospaced)).foregroundStyle(c.endedFull ? P.ink : P.orange).frame(width: 60, alignment: .trailing)
                }
                .foregroundStyle(P.ink)
            }
        }
    }

    /// Every 2-minute check of this pack (Bench CHECK / LAB), newest first.
    private func quickChecksCard(_ p: Pack) -> some View {
        let list = QuickCheck.load(serial: p.serial)
        return card(tr("2-MINUTE CHECKS OF THIS PACK")) {
            if list.isEmpty {
                Text(tr("No 2-minute check yet. Type the serial on the Bench and press CHECK 2 MIN."))
                    .font(.system(size: 12)).foregroundStyle(P.mute)
            }
            ForEach(Array(list.prefix(6).enumerated()), id: \.offset) { _, r in
                let d = r.dropMilliVolts
                let med = d.count == 23 ? d.sorted()[11] : 0
                let out = d.enumerated().filter { $0.element >= med + 40 }.map { "\($0.offset + 1)" }
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(QuickCheck.dateText(r.at)).font(.system(size: 12, design: .monospaced))
                        Spacer()
                        Text(out.isEmpty ? tr("all cells even") : tr("cell") + " " + out.joined(separator: ", ") + " " + tr("weaker"))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(out.isEmpty ? P.ink : P.orange)
                    }
                    Text(String(format: "%@ %.0f mV · %@ %.1f V", tr("cells dropped about"), med, tr("pack"), r.packDropVolts))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(P.mute)
                }
            }
        }
    }

    /// A Segway runs as far as its weaker pack, so the best partner is the
    /// pack closest in capacity.
    private func pairCard(_ p: Pack) -> some View {
        let others = allPacks.filter { $0.serial != p.serial }
            .sorted { abs($0.ah - p.ah) < abs($1.ah - p.ah) }.prefix(3)
        return card(tr("CLOSEST IN MEASURED CAPACITY")) {
            ForEach(Array(others)) { o in
                HStack(spacing: 10) {
                    gradeChip(o.grade, size: 10)
                    Text(o.serial).font(.system(size: 12, design: .monospaced))
                    Spacer()
                    Text(String(format: "%.2f Ah", o.ah)).font(.system(size: 12, weight: .semibold, design: .monospaced))
                    Text(String(format: "%+.2f", o.ah - p.ah)).font(.system(size: 11, design: .monospaced)).foregroundStyle(P.mute).frame(width: 50, alignment: .trailing)
                    Text("est. \(Int(min(o.ah, p.ah) * 38 / 5.2)) km").font(.system(size: 11, design: .monospaced)).foregroundStyle(P.mute).frame(width: 80, alignment: .trailing)
                }
                .foregroundStyle(P.ink)
            }
        }
    }

    /// The 20 x 10 mm sticker, both designs, at about twice real size.
    private func labelCard(_ p: Pack) -> some View {
        card(tr("STICKER · 20 x 10 MM")) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach([PackLabel.Style.qr], id: \.self) { st in
                    VStack(alignment: .leading, spacing: 8) {
                        PackLabel(test: p.latest, grade: p.grade.rawValue, style: st)
                            .scaleEffect(1.2, anchor: .topLeading)
                            .frame(width: 240, height: 120, alignment: .topLeading)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(P.line))
                        Button(tr("Save label")) {
                            if let folder = PackLabel.save(test: p.latest, grade: p.grade.rawValue, style: st) {
                                NSWorkspace.shared.activateFileViewerSelecting([folder])
                            }
                        }
                    }
                }
                Spacer()
            }
            Text(tr("PNG, 203 and 600 dpi, in the Labels folder."))
                .font(.system(size: 10)).foregroundStyle(P.mute)
        }
    }

    /// The label year is the case, not the cells. Refurbished packs keep their
    /// old label, so the cell age is recorded here, for every test of the pack.
    private func cellsCard(_ p: Pack) -> some View {
        card(tr("PACK DETAILS")) {
            HStack(spacing: 10) {
                Text(tr("Owner")).font(.system(size: 12))
                TextField(tr("ours, or e.g. Office B"), text: $ownerDraft).textFieldStyle(.roundedBorder)
                Button(tr("Save")) {
                    let o = ownerDraft.trimmingCharacters(in: .whitespaces)
                    for var t in p.tests { t.customer = o; library.update(t) }
                }
                Spacer()
            }
            .foregroundStyle(P.ink)
            HStack(spacing: 10) {
                Text(tr("Cells")).font(.system(size: 12))
                TextField("year", text: $cellsYearDraft).textFieldStyle(.roundedBorder).frame(width: 54)
                Picker("", selection: $cellsKindDraft) {
                    Text(tr("full")).tag("full"); Text(tr("part")).tag("partial")
                }
                .pickerStyle(.segmented).frame(width: 96)
                Button(tr("Save")) {
                    let y = Int(cellsYearDraft.trimmingCharacters(in: .whitespaces))
                    for var t in p.tests {
                        t.cellsReplacedYear = y
                        t.cellsReplacedKind = y == nil ? nil : cellsKindDraft
                        library.update(t)
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(P.ink)
        }
        .onAppear { syncDrafts(p) }
        .onChange(of: p.serial) { _ in syncDrafts(p) }
    }

    private func syncDrafts(_ p: Pack) {
        cellsYearDraft = p.latest.cellsReplacedYear.map(String.init) ?? ""
        ownerDraft = p.latest.customer
        cellsKindDraft = p.latest.cellsReplacedKind ?? "full"
        noteDraft = p.latest.notes
    }

    private var unsortedPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: P.gap) {
                card(tr("RUNS WITHOUT A SERIAL")) {
                    Text(tr("Give them the pack's serial so they join its history.")).font(.system(size: 12)).foregroundStyle(P.mute)
                    ForEach(unsorted, id: \.id) { t in
                        HStack(spacing: 10) {
                            Text(t.dateText).font(.system(size: 12, design: .monospaced))
                            Text(String(format: "%.2f Ah · %.0f Wh", t.ahTotal, t.wattHours)).font(.system(size: 12, weight: .semibold, design: .monospaced))
                            Spacer()
                            if !t.minutes.isEmpty { Button(tr("Timelapse")) { playbackTest = t } }
                            TextField("serial", text: $assignDraft).textFieldStyle(.roundedBorder).frame(width: 150)
                            Button(tr("Set")) {
                                let v = assignDraft.trimmingCharacters(in: .whitespaces)
                                guard !v.isEmpty else { return }
                                library.setSerial(v, on: t)
                                assignDraft = ""
                            }
                        }
                        .foregroundStyle(P.ink)
                    }
                }
            }
        }
    }

    /// Every passport ends with what the numbers are and are not.
    private var disclaimer: some View {
        Text(tr("Measured values from one bench test under the conditions shown (2 A, cutoff as stated, room temperature). They describe this test only. They are not a guarantee of range, life or safety, and not a repair instruction."))
            .font(.system(size: 10)).foregroundStyle(P.mute)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func notesCard(_ t: StoredTest) -> some View {
        card(tr("NOTES")) {
            TextEditor(text: $noteDraft)
                .font(.system(size: 12))
                .frame(minHeight: 60)
                .scrollContentBackground(.hidden)
                .onAppear { noteDraft = t.notes }
            HStack {
                Spacer()
                Button(tr("Save note")) {
                    var u = t; u.notes = noteDraft; library.update(u)
                }
                .disabled(noteDraft == t.notes)
            }
        }
    }

    private func card<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 10, weight: .medium, design: .monospaced)).kerning(1.6).foregroundStyle(P.mute)
            content()
        }
        .padding(18)
        // Fills its slot, so cards side by side end at the same line (owner 21 Oct).
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(P.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(P.line))
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 14, height: 4)
            Text(t).font(.system(size: 10, design: .monospaced)).foregroundStyle(P.mute)
        }
    }
}


/// One cell in the behaviour card: its rank in leaving the others, its end
/// value in mV against the median, its number.
struct BehaviourCellChip: View {
    let c: CellBehaviour.Cell
    let rank: Int?

    private var col: Color { c.kind.color(ok: P.mute, orange: P.orange, alarm: P.alarm, high: P.high) }
    private var even: Bool { c.kind == .even }
    private var tip: String {
        var s = String(format: "%@  %.3f V at the end, %+.0f mV against the median (start %+.0f mV)", c.name, c.endVolts, c.endMV, c.startMV)
        if let a = c.leftAtAh { s += String(format: ", left the others at %.2f Ah", a) }
        if let u = c.under3VAtAh { s += String(format: ", under 3.0 V at %.2f Ah", u) }
        return s
    }

    var body: some View {
        VStack(spacing: 3) {
            Text(rank.map { "#\($0 + 1)" } ?? " ")
                .font(.system(size: 9, weight: .heavy, design: .monospaced)).foregroundStyle(col)
            Text(String(format: "%+.0f", c.endMV))
                .font(.system(size: 10, weight: even ? .regular : .bold, design: .monospaced))
                .foregroundStyle(even ? P.ink : col)
                .minimumScaleFactor(0.6).lineLimit(1)
            Text("\(c.index + 1)").font(.system(size: 9, design: .monospaced)).foregroundStyle(P.mute)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 4).fill(even ? Color.clear : col.opacity(0.12)))
        .help(tip)
    }
}

/// Pairs the whole fleet so each Segway gets two packs of similar capacity
/// (IDEAS M6). A Segway runs as far as its weaker pack, so after sorting by
/// Ah, pairing neighbours minimises the capacity left unused. Measurements
/// only: the table shows what each pairing would give, it does not decide.
struct PairingSheet: View {
    let packs: [PackScreen.Pack]
    @Environment(\.dismiss) private var dismiss

    private var pairs: [(PackScreen.Pack, PackScreen.Pack?)] {
        let sorted = packs.sorted { $0.ah > $1.ah }
        return stride(from: 0, to: sorted.count, by: 2).map { i in (sorted[i], i + 1 < sorted.count ? sorted[i + 1] : nil) }
    }

    private func km(_ ah: Double) -> Double { ah * 38 / 5.2 }

    var body: some View {
        let full = pairs.filter { $0.1 != nil }
        let lost = full.reduce(0.0) { $0 + km($1.0.ah) - km($1.1!.ah) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("PAIR THE FLEET")).font(.system(size: 12, weight: .bold, design: .monospaced)).kerning(2)
                Spacer()
                Button(tr("Done")) { dismiss() }
            }
            Text("Packs sorted by measured Ah and paired with their neighbour. A Segway runs as far as its weaker pack; \"unused\" is the extra range the stronger pack cannot give in that pair. Estimates on Segway's i2 figure (38 km at 5.2 Ah).")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 24) {
                Text("\(full.count) Segways").font(.system(size: 16, weight: .semibold, design: .monospaced))
                Text(String(format: "unused in total: %.1f km", lost)).font(.system(size: 13, design: .monospaced)).foregroundStyle(.secondary)
                if pairs.contains(where: { $0.1 == nil }) { Text(tr("1 pack left over")).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary) }
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(pairs.enumerated()), id: \.offset) { i, pr in
                        HStack(spacing: 12) {
                            Text(String(format: "%02d", i + 1)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 24)
                            Text("\(pr.0.serial)  \(String(format: "%.2f", pr.0.ah))").font(.system(size: 12, design: .monospaced))
                            Text("+").foregroundStyle(.secondary)
                            Text(pr.1.map { "\($0.serial)  \(String(format: "%.2f", $0.ah))" } ?? "—").font(.system(size: 12, design: .monospaced))
                            Spacer()
                            if let b = pr.1 {
                                Text(String(format: "est. %.0f km", km(min(pr.0.ah, b.ah)))).font(.system(size: 12, weight: .semibold, design: .monospaced))
                                Text(String(format: "unused %.1f km", km(pr.0.ah) - km(b.ah))).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 110, alignment: .trailing)
                            }
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 760, height: 620)
    }
}

/// Passport background (IDEAS N10): a dot field lit in the band colour up to
/// the pack's share of a new pack's capacity, each dot twinkling on its own
/// slow clock. Different from the Bench's wave on purpose.
struct CapacityDots: View {
    let percent: Double
    let tone: Color
    @AppStorage(Motion.key) private var motion = "full"

    var body: some View {
        // Pre-rendered: a still field plus 4 twinkle pictures (each holds a
        // quarter of the lit dots) fading on their own clocks. 5 layers.
        PaintedLayers(token: "\(Int(percent))\(tone)\(motion)") { size in
            // Pattern tiles (a few KB): the twinkle group of a dot is
            // (row + 3 col) mod 4, so the field repeats every 4 x 4 dots.
            let step: CGFloat = 16
            let edge = size.width * CGFloat(min(1, max(0, percent / 100)))
            let one = CGSize(width: step, height: step), four = CGSize(width: step * 4, height: step * 4)
            func dot(_ r: CGFloat, _ c: CGColor) -> (CGContext, CGSize) -> Void {
                { ctx, _ in ctx.setFillColor(c); ctx.fillEllipse(in: CGRect(x: step / 2 - r, y: step / 2 - r, width: 2 * r, height: 2 * r)) }
            }
            func group(_ g: Int) -> (CGContext, CGSize) -> Void {
                { ctx, _ in
                    ctx.setFillColor(cgc(tone, 0.25))
                    for row in 0..<4 { for col in 0..<4 where (row + 3 * col) % 4 == g {
                        let x = step * (CGFloat(col) + 0.5), y = step * (CGFloat(row) + 0.5)
                        ctx.fillEllipse(in: CGRect(x: x - 1.8, y: y - 1.8, width: 3.6, height: 3.6))
                    } }
                }
            }
            var out: [PaintedLayers.Painted] = [
                .init(draw: dot(0.9, cgc(P.dot, 0.035)), tile: one),
                .init(draw: dot(1.0, cgc(tone, motion == "minimal" ? 0.14 : 0.05)), tile: one, width: edge)
            ]
            if motion == "minimal" { return out }
            for g in 0..<4 {
                out.append(.init(draw: group(g), animate: { l, _ in
                    let a = CAKeyframeAnimation(keyPath: "opacity")
                    a.values = [0, 0, 1, 0, 0]; a.keyTimes = [0, 0.3, 0.5, 0.7, 1]
                    a.duration = [3.1, 4.3, 5.6, 7.2][g]
                    a.beginTime = CACurrentMediaTime() - Double(g) * 1.3
                    l.opacity = 0
                    l.add(calm(a, fps: 12), forKey: "tw")
                }, tile: four, width: edge))
            }
            return out
        }
        .allowsHitTesting(false)
    }
}
