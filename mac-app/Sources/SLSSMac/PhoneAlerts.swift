import EventKit
import Foundation

/// Alerts that reach the owner's iPhone and Watch without any extra app.
///
/// A Mac notification stays on the Mac. A reminder in an iCloud list does
/// not: iCloud syncs it, and the phone rings with a normal Reminders alert,
/// usually within seconds to a minute. Free, native, and it needs nothing
/// but the Apple ID the Mac is already signed in with (archive/REDESIGN.md § 4).
///
/// Each alert is a reminder due now with an alarm a few seconds ahead, in a
/// list called "Plateau". Off until the owner turns it on, because turning it
/// on asks macOS for Reminders access.
@MainActor
final class PhoneAlerts: ObservableObject {
    static let listName = "Plateau"

    @Published var enabled: Bool = UserDefaults.standard.bool(forKey: "phoneAlerts") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "phoneAlerts")
            if enabled { Task { await requestAccess() } }
        }
    }
    @Published private(set) var status: String = "off"

    private let store = EKEventStore()
    private var lastSent: [String: Date] = [:]

    init() {
        if enabled { Task { await requestAccess() } }
    }

    func requestAccess() async {
        do {
            let granted: Bool
            if #available(macOS 14.0, *) {
                granted = try await store.requestFullAccessToReminders()
            } else {
                granted = try await store.requestAccess(to: .reminder)
            }
            status = granted ? (calendar() != nil ? "on · list \(Self.listName)" : "no iCloud list") : "Reminders access refused"
        } catch {
            status = "error: \(error.localizedDescription)"
        }
    }

    /// Sends one alert. The same kind is not repeated within `quiet` seconds,
    /// so a flapping signal cannot fill the phone.
    func send(_ kind: String, title: String, notes: String? = nil, quiet: TimeInterval = 120) {
        guard enabled else { return }
        if let last = lastSent[kind], Date().timeIntervalSince(last) < quiet { return }
        guard let cal = calendar() else { status = "no iCloud list"; return }
        let r = EKReminder(eventStore: store)
        r.calendar = cal
        r.title = title
        r.notes = notes
        let now = Date()
        // The alarm must still be in the future when the iPhone receives the
        // reminder through iCloud, or iOS does not ring. 5 s rang only the
        // Mac (2026-10-19); 45 s leaves room for the sync.
        let ring = now.addingTimeInterval(45)
        r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: ring)
        r.addAlarm(EKAlarm(absoluteDate: ring))
        do {
            try store.save(r, commit: true)
            lastSent[kind] = now
            status = "sent \(DateFormatter.localizedString(from: now, dateStyle: .none, timeStyle: .short)): \(title)"
        } catch {
            status = "error: \(error.localizedDescription)"
        }
    }

    /// The "Plateau" list on the iCloud account, created on first use. A list
    /// "On My Mac" would never reach the phone, so it is not used.
    private func calendar() -> EKCalendar? {
        let all = store.calendars(for: .reminder)
        if let c = all.first(where: { $0.title == Self.listName && $0.source.sourceType == .calDAV }) { return c }
        guard let icloud = store.sources.first(where: { $0.sourceType == .calDAV && $0.title.lowercased().contains("icloud") })
                ?? store.sources.first(where: { $0.sourceType == .calDAV }) else { return nil }
        let c = EKCalendar(for: .reminder, eventStore: store)
        c.title = Self.listName
        c.source = icloud
        do { try store.saveCalendar(c, commit: true); return c } catch { return nil }
    }
}
