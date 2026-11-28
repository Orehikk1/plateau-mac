import SwiftUI
import Charts
import AppKit

/// The Library: every finished test, kept so a pack can be judged against its
/// own past rather than only against a reference curve.
///
/// This is the page that earns its keep years after it is written. A pack
/// measured at 5.1 Ah tells you one thing on its own; the same pack measured
/// at 5.4 Ah three years ago tells you it has lost 6 % and roughly how fast.
/// The left column is the packs, the right is one pack's history.
struct LibraryScreen: View {
    @ObservedObject var session: TestSession
    @ObservedObject private var library = BatteryLibrary.shared

    @State private var selectedSerial: String?
    @State private var search = ""
    @State private var notesDraft = ""
    @State private var editingNotesFor: String?
    @State private var serialDraft = ""
    @State private var editingSerialFor: String?
    @State private var bulkSerial = ""
    /// The run whose timelapse is open, if any.
    @State private var playbackTest: StoredTest?
    /// Which field holds the keyboard.
    ///
    /// Without this, selecting a group of unlabelled tests left the caret
    /// wherever it happened to be — usually the search box — so typing the
    /// serial silently filtered the pack list instead of naming the pack.
    /// When the assign panel appears it is the only thing on screen worth
    /// typing into, so it takes the keyboard.
    @FocusState private var focus: Field?

    private enum Field: Hashable { case search, bulkSerial, rowSerial }

    var body: some View {
        HStack(alignment: .top, spacing: DS.S.sm) {
            packColumn.frame(width: 300)
            detailColumn
        }
        .padding(DS.S.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageBackground()
        .onAppear {
            library.reload()
            openPlaybackIfAsked()
        }
        .sheet(item: $playbackTest) { test in
            PlaybackView(test: test)
        }
    }

    /// Opens a timelapse straight from the command line, for verification:
    ///
    ///     open "SL-SS Mac.app" --args -screen library -playback 1
    ///
    /// Same convention as `-screen` and `-autostart`, and for the same reason:
    /// the rows in this list are not reachable from the accessibility tree, so
    /// without a hook like this the only way to check the timelapse actually
    /// draws is to click it by hand. `1` means the most recent run.
    private func openPlaybackIfAsked() {
        guard UserDefaults.standard.string(forKey: "playback") != nil else { return }
        let n = max(1, UserDefaults.standard.integer(forKey: "playback"))
        let all = library.tests.sorted { $0.startedAt > $1.startedAt }
        guard all.indices.contains(n - 1) else { return }
        playbackTest = all[n - 1]
    }

    // MARK: Packs

    private var filteredPacks: [(serial: String, tests: [StoredTest])] {
        let key = BatteryLibrary.normalise(search)
        guard !key.isEmpty else { return library.packs }
        return library.packs.filter {
            BatteryLibrary.normalise($0.serial).contains(key)
                || $0.tests.contains { BatteryLibrary.normalise($0.customer).contains(key) }
        }
    }

    private var packColumn: some View {
        Panel(title: "Packs", plate: "30", mark: DS.C.markRecord,
              accessory: "\(library.packs.count) pack\(library.packs.count == 1 ? "" : "s") · \(library.tests.count) test\(library.tests.count == 1 ? "" : "s")",
              fills: true, contentFills: true) {
            VStack(alignment: .leading, spacing: DS.S.sm) {
                TextField("Search serial or customer", text: $search)
                    .textFieldStyle(.plain)
                    .focused($focus, equals: .search)
                    .font(DS.F.value)
                    .padding(.horizontal, DS.S.sm)
                    .padding(.vertical, DS.S.xs)
                    .background(DS.C.raised)
                    .clipShape(RoundedRectangle(cornerRadius: DS.radiusSmall))
                    .overlay(RoundedRectangle(cornerRadius: DS.radiusSmall)
                        .strokeBorder(DS.C.border, lineWidth: 1))

                if library.tests.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        VStack(spacing: DS.S.xs) {
                            ForEach(filteredPacks, id: \.serial) { pack in
                                packRow(pack)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                Button("Show in Finder") { revealLibrary() }
                    .frame(maxWidth: .infinity)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: DS.S.sm) {
            Text("No tests yet.")
                .font(DS.F.body)
                .foregroundStyle(DS.C.textSecondary)
            Text("""
                A finished discharge is written here automatically, as long as it ran for at least \
                \(TestSession.minimumArchivedMinutes) minutes. Enter the pack's serial number before starting, \
                because that is what a re-test years from now is matched on.
                """)
                .font(DS.F.micro)
                .foregroundStyle(DS.C.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Text(BatteryLibrary.folder.path)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(DS.C.textTertiary)
                .textSelection(.enabled)
        }
    }

    private func packRow(_ pack: (serial: String, tests: [StoredTest])) -> some View {
        let selected = selectedSerial == pack.serial
        let latest = pack.tests.last
        let trend = capacityTrend(pack.tests)
        return Button {
            selectedSerial = pack.serial
            if pack.serial == BatteryLibrary.noSerialLabel { focusBulkSerialSoon() } else { focus = nil }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(pack.serial)
                        .font(DS.F.value)
                        .foregroundStyle(pack.serial == BatteryLibrary.noSerialLabel
                                         ? DS.C.warning : DS.C.text)
                        .lineLimit(1)
                    Spacer(minLength: DS.S.xs)
                    Text(latest.map { String(format: "%.2f Ah", $0.ahToStatusRed) } ?? unknownValue)
                        .font(DS.F.value)
                        .foregroundStyle(DS.C.text)
                }
                HStack(spacing: DS.S.sm) {
                    Text("\(pack.tests.count) test\(pack.tests.count == 1 ? "" : "s")")
                        .font(DS.F.micro)
                        .foregroundStyle(DS.C.textTertiary)
                    if let trend {
                        Text(trend.text)
                            .font(DS.F.micro)
                            .foregroundStyle(trend.tone)
                    }
                    Spacer(minLength: 0)
                    Text(latest?.dateText ?? "")
                        .font(DS.F.micro)
                        .foregroundStyle(DS.C.textTertiary)
                }
            }
            .padding(.horizontal, DS.S.sm)
            .padding(.vertical, DS.S.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? DS.C.accent.opacity(0.12) : DS.C.raised)
            .clipShape(RoundedRectangle(cornerRadius: DS.radiusSmall))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusSmall)
                .strokeBorder(selected ? DS.C.accent.opacity(0.5) : DS.C.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Change from the first test to the latest, as a percentage of the first.
    ///
    /// Only shown once there are two tests to compare. One measurement is not
    /// a trend, and presenting it as one would be exactly the kind of invented
    /// number this project refuses to print.
    private func capacityTrend(_ tests: [StoredTest]) -> (text: String, tone: Color)? {
        guard tests.count >= 2,
              let first = tests.first, let last = tests.last,
              first.ahToStatusRed > 0 else { return nil }
        let delta = (last.ahToStatusRed - first.ahToStatusRed) / first.ahToStatusRed * 100
        let years = last.startedAt.timeIntervalSince(first.startedAt) / (365.25 * 24 * 3600)
        let span = years >= 0.6 ? String(format: " over %.1f y", years) : ""
        let tone: Color = delta <= -12 ? DS.C.alarm : (delta <= -5 ? DS.C.warning : DS.C.ok)
        return (String(format: "%+.1f %%%@", delta, span), tone)
    }

    // MARK: Detail

    @ViewBuilder
    private var detailColumn: some View {
        if let serial = selectedSerial,
           let pack = library.packs.first(where: { $0.serial == serial }) {
            VStack(spacing: DS.S.sm) {
                if pack.serial == BatteryLibrary.noSerialLabel {
                    assignPanel(pack)
                        .onAppear { focusBulkSerialSoon() }
                }
                historyPanel(pack)
                testsPanel(pack)
            }
        } else {
            Panel(title: "History", plate: "31", mark: DS.C.markRecord, fills: true) {
                VStack(alignment: .leading, spacing: DS.S.sm) {
                    Text(library.tests.isEmpty
                         ? "Run a test and it will appear here."
                         : "Select a pack to see how it has changed.")
                        .font(DS.F.body)
                        .foregroundStyle(DS.C.textSecondary)
                    if let error = library.lastError {
                        Banner(text: error, tone: DS.C.alarm)
                    }
                    if let reason = session.notArchivedReason {
                        Banner(text: reason, tone: DS.C.warning)
                    }
                }
            }
        }
    }

    /// Assigning a serial to a whole group of unlabelled tests.
    ///
    /// The serial is what a re-test years from now is matched on, so a test
    /// without one is a measurement that cannot be compared to anything. This
    /// is the screen's most important control when it appears, so it appears
    /// at the top and says what it is for.
    private func assignPanel(_ pack: (serial: String, tests: [StoredTest])) -> some View {
        Panel(title: "Assign serial number", plate: "33", mark: DS.C.markRecord) {
            VStack(alignment: .leading, spacing: DS.S.sm) {
                Text("\(pack.tests.count) test\(pack.tests.count == 1 ? "" : "s") here \(pack.tests.count == 1 ? "has" : "have") no serial number, so \(pack.tests.count == 1 ? "it cannot" : "they cannot") be matched against a future re-test of the same pack.")
                    .font(DS.F.body)
                    .foregroundStyle(DS.C.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: DS.S.sm) {
                    TextField("Serial number, e.g. C12345678901", text: $bulkSerial)
                        .textFieldStyle(.plain)
                        .focused($focus, equals: .bulkSerial)
                        .font(DS.F.value)
                        .padding(.horizontal, DS.S.sm)
                        .padding(.vertical, DS.S.xs)
                        .background(DS.C.raised)
                        .clipShape(RoundedRectangle(cornerRadius: DS.radiusSmall))
                        .overlay(RoundedRectangle(cornerRadius: DS.radiusSmall)
                            .strokeBorder(DS.C.border, lineWidth: 1))
                        .onSubmit { applyBulkSerial(pack) }

                    Button(pack.tests.count == 1 ? "Apply" : "Apply to all \(pack.tests.count)") {
                        applyBulkSerial(pack)
                    }
                    .buttonStyle(PlateauButtonStyle(prominent: true))
                    .disabled(bulkSerial.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if pack.tests.count > 1 {
                    Footnote(
                        short: "Applies to every test in this group. Use the Serial button on a row to set one individually.",
                        full: "If these tests are of different packs, set them one at a time from the Serial button on each row instead. Renaming also renames the files on disk, so the folder stays readable without this app."
                    )
                }
            }
        }
    }

    /// Moves the caret into the serial field once SwiftUI has finished
    /// rebuilding the view tree.
    ///
    /// Setting `@FocusState` in the same turn as the selection change does not
    /// stick — the field being focused does not exist yet at that point, and
    /// the keyboard stays wherever it was, which is usually the search box.
    /// One run-loop hop later it does.
    private func focusBulkSerialSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focus = .bulkSerial }
    }

    private func applyBulkSerial(_ pack: (serial: String, tests: [StoredTest])) {
        let trimmed = bulkSerial.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        library.setSerial(trimmed, onAll: pack.tests)
        bulkSerial = ""
        selectedSerial = library.packs.first { BatteryLibrary.normalise($0.serial) == BatteryLibrary.normalise(trimmed) }?.serial
    }

    private func historyPanel(_ pack: (serial: String, tests: [StoredTest])) -> some View {
        Panel(title: "Capacity history — \(pack.serial)", plate: "31", mark: DS.C.markRecord,
              accessory: pack.tests.first.flatMap { $0.packYear.map { "built \($0)" } },
              fills: true, contentFills: true) {
            VStack(alignment: .leading, spacing: DS.S.sm) {
                if pack.tests.count < 2 {
                    Text("One test so far. A second one, months or years from now, is what makes this a history.")
                        .font(DS.F.micro)
                        .foregroundStyle(DS.C.textTertiary)
                }
                Chart {
                    RuleMark(y: .value("Reference", pack.tests.first?.referenceCapacityAh ?? 5.2))
                        .foregroundStyle(DS.C.textTertiary.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .annotation(position: .top, alignment: .leading) {
                            Text("5.2 Ah reference")
                                .font(DS.F.micro)
                                .foregroundStyle(DS.C.textTertiary)
                        }
                    ForEach(pack.tests) { t in
                        LineMark(x: .value("Date", t.startedAt), y: .value("Ah", t.ahToStatusRed))
                            .foregroundStyle(DS.C.accent)
                        PointMark(x: .value("Date", t.startedAt), y: .value("Ah", t.ahToStatusRed))
                            .foregroundStyle(DS.C.accent)
                    }
                }
                .chartYAxisLabel("Ah")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func testsPanel(_ pack: (serial: String, tests: [StoredTest])) -> some View {
        Panel(title: "Tests", plate: "32", mark: DS.C.markRecord, accessory: "\(pack.tests.count)", fills: true, contentFills: true) {
            ScrollView {
                VStack(spacing: DS.S.xs) {
                    ForEach(pack.tests.reversed()) { test in
                        testRow(test)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 300)
    }

    private func testRow(_ test: StoredTest) -> some View {
        VStack(alignment: .leading, spacing: DS.S.xs) {
            HStack(spacing: DS.S.md) {
                Text(test.dateText).font(DS.F.value).foregroundStyle(DS.C.text)
                Spacer(minLength: 0)
                metric(String(format: "%.2f", test.ahToStatusRed), "Ah")
                metric(String(format: "%.0f", test.wattHours), "Wh")
                metric(String(format: "%.0f", test.capacityPercent), "%")
                metric("\(test.rangeI2Km)", "km i2")
                metric(test.durationText, "")
                // Replay this run as a timelapse. The interesting question a
                // month later is not the final number — that is in the row
                // already — but the shape that produced it.
                Button { playbackTest = test } label: {
                    Text("▶ Timelapse")
                        .font(DS.F.key)
                        .foregroundStyle(DS.C.keyLegend)
                        .padding(.horizontal, DS.S.sm)
                        .padding(.vertical, 2)
                        .background(DS.C.keyFace)
                        .clipShape(RoundedRectangle(cornerRadius: DS.radiusKey))
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: DS.S.md) {
                if test.isImported {
                    Text("IMPORTED — vendor protocol")
                        .font(DS.F.micro)
                        .foregroundStyle(DS.C.accent)
                }
                if test.wasReplay {
                    Text("REPLAY").font(DS.F.micro).foregroundStyle(DS.C.warning)
                }
                if test.wentStatusRed {
                    Text("went status-red").font(DS.F.micro).foregroundStyle(DS.C.alarm)
                }
                Text("cutoff \(Int(test.cutoffVolts)) V · \(String(format: "%.1f", test.dischargeCurrentAmps)) A")
                    .font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
                if let spread = test.cellSpreadVolts {
                    Text(String(format: "spread %.3f V", spread))
                        .font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
                }
                Text(test.tester.isEmpty ? "" : "· \(test.tester)")
                    .font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
                Spacer(minLength: 0)
                Button(test.serial.isEmpty ? "Set serial" : "Serial") {
                    editingSerialFor = test.id
                    serialDraft = test.serial
                    focus = .rowSerial
                }
                .font(DS.F.micro)
                Button(editingNotesFor == test.id ? "Save note" : "Note") {
                    if editingNotesFor == test.id {
                        var updated = test
                        updated.notes = notesDraft
                        library.update(updated)
                        editingNotesFor = nil
                    } else {
                        notesDraft = test.notes
                        editingNotesFor = test.id
                    }
                }
                .font(DS.F.micro)
            }
            if editingSerialFor == test.id {
                HStack(spacing: DS.S.sm) {
                    TextField("Serial number", text: $serialDraft)
                        .textFieldStyle(.plain)
                        .focused($focus, equals: .rowSerial)
                        .font(DS.F.value)
                        .padding(.horizontal, DS.S.sm)
                        .padding(.vertical, DS.S.xs)
                        .background(DS.C.raised)
                        .clipShape(RoundedRectangle(cornerRadius: DS.radiusSmall))
                    Button("Save") {
                        library.setSerial(serialDraft, on: test)
                        selectedSerial = nil
                        editingSerialFor = nil
                    }
                    .disabled(serialDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Cancel") { editingSerialFor = nil }
                }
            }
            if editingNotesFor == test.id {
                TextField("Note", text: $notesDraft)
                    .textFieldStyle(.plain)
                    .font(DS.F.body)
                    .padding(.horizontal, DS.S.sm)
                    .padding(.vertical, DS.S.xs)
                    .background(DS.C.raised)
                    .clipShape(RoundedRectangle(cornerRadius: DS.radiusSmall))
            } else if !test.notes.isEmpty {
                Text(test.notes)
                    .font(DS.F.micro)
                    .foregroundStyle(DS.C.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, DS.S.sm)
        .padding(.vertical, DS.S.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.C.raised)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusSmall))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusSmall)
            .strokeBorder(DS.C.border, lineWidth: 1))
    }

    private func metric(_ value: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(value).font(DS.F.value).monospacedDigit().foregroundStyle(DS.C.text)
            if !unit.isEmpty {
                Text(unit).font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
            }
        }
    }

    private func revealLibrary() {
        try? FileManager.default.createDirectory(at: BatteryLibrary.folder,
                                                 withIntermediateDirectories: true)
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: BatteryLibrary.folder.path)
    }
}
