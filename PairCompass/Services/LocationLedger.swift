import Foundation
import Observation
import UserNotifications

/// Consent, the record of who received my position, and the monthly notice.
@MainActor
@Observable
final class LocationLedger {

    private(set) var consent: LocationConsent?
    private(set) var log: ProvisionLog
    /// When the record was last put in front of the person.
    private(set) var lastNoticeAt: Date?

    /// A store screenshot or the review recording drives itself; it only ever
    /// uses the demo, so there is nothing to agree to.
    private let isBypassed: Bool
    private let defaults: UserDefaults
    private var lastWrite = Date.distantPast

    private enum Key {
        static let consent = "locationConsent"
        static let log = "provisionLog"
        static let notice = "provisionNoticeAt"
    }

    init(defaults: UserDefaults, isBypassed: Bool) {
        self.defaults = defaults
        self.isBypassed = isBypassed
        consent = defaults.data(forKey: Key.consent)
            .flatMap { try? JSONDecoder().decode(LocationConsent.self, from: $0) }
        log = defaults.data(forKey: Key.log)
            .flatMap { try? JSONDecoder().decode(ProvisionLog.self, from: $0) } ?? ProvisionLog()
        lastNoticeAt = defaults.object(forKey: Key.notice) as? Date
        #if DEBUG
        // `-LocationConsent YES`: a UI test that is not about the consent screen.
        if defaults.bool(forKey: "LocationConsent"), consent == nil { agree() }
        #endif
    }

    var hasConsent: Bool { isBypassed || consent?.isCurrent == true }

    func agree(at now: Date = Date()) {
        consent = LocationConsent(version: LocationConsent.currentVersion, agreedAt: now)
        defaults.set(try? JSONEncoder().encode(consent), forKey: Key.consent)
        markNoticed(at: now)
    }

    /// Takes the agreement back. The record goes with it (제24조); the caller
    /// deletes the server copies of what is returned.
    func withdraw() -> [ProvisionEntry] {
        let gone = log.entries
        consent = nil
        log = ProvisionLog()
        lastNoticeAt = nil
        [Key.consent, Key.log, Key.notice].forEach(defaults.removeObject)
        LocationNotice.cancel()
        return gone
    }

    // MARK: - Record

    func note(groupCode: String, to recipients: [ProvisionEntry.Recipient], at now: Date = Date()) {
        let isNews = log.note(groupCode: groupCode, to: recipients, at: now)
        // Facing sends every few seconds; the disk does not need each one.
        if isNews || now.timeIntervalSince(lastWrite) > 60 { save() }
    }

    func markSaved(_ entry: ProvisionEntry) {
        log.markSaved(entry)
        save()
    }

    func remove(_ entries: [ProvisionEntry]) {
        guard !entries.isEmpty else { return }
        log.remove(entries)
        save()
    }

    func save() {
        guard hasConsent else { return }
        lastWrite = Date()
        defaults.set(try? JSONEncoder().encode(log), forKey: Key.log)
    }

    // MARK: - Monthly notice

    /// Thirty days have gone by and somebody received my position in them.
    func isNoticeDue(at now: Date = Date()) -> Bool {
        guard let since = lastNoticeAt, consent != nil,
              now.timeIntervalSince(since) >= ProvisionLog.noticeInterval else { return false }
        return !log.recipients(since: since).isEmpty
    }

    func markNoticed(at now: Date = Date()) {
        lastNoticeAt = now
        defaults.set(now, forKey: Key.notice)
    }

    /// The same notice as a notification, for when the app stays closed.
    func scheduleNotice() {
        guard let since = lastNoticeAt, consent != nil else { return LocationNotice.cancel() }
        LocationNotice.schedule(names: log.recipients(since: since),
                                at: since.addingTimeInterval(ProvisionLog.noticeInterval))
    }
}

/// "지난 30일 동안 …님에게 위치를 제공했어요" — planned on this phone only.
enum LocationNotice {
    static let category = "LOCATION_NOTICE"
    private static let id = "location.notice"

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }

    static func schedule(names: [String], at date: Date) {
        cancel()
        let wait = date.timeIntervalSinceNow
        guard !names.isEmpty, wait > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "위치 제공 내역을 알려 드려요")
        content.body = String(localized: "지난 30일 동안 \(names.formatted(.list(type: .and)))님에게 방향과 거리를 보여 주려고 내 위치를 제공했어요. 날짜별 내역은 앱에서 볼 수 있어요.")
        content.sound = .default
        content.categoryIdentifier = category
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: id, content: content,
                                  trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
    }
}
