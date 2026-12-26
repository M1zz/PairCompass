import Foundation

/// The person's agreement to the location terms: using my position, and handing
/// the blurred one to the people in my groups. Nothing is read or sent before it
/// (위치정보법 제19조). Kept on this phone; withdrawing removes it.
struct LocationConsent: Codable, Equatable {
    var version: Int
    var agreedAt: Date

    /// Raised when the terms change in a way that has to be agreed to again.
    static let currentVersion = 1

    var isCurrent: Bool { version >= Self.currentVersion }
}

/// Who runs the service, as the terms have to name them.
enum OperatorInfo {
    static let name = "리이오"
    static let email = PairCompassSpec.developerEmail
    /// The law wants both in the terms. The same as on the filed report (2026-12-26).
    static let address = "경기도 용인시 수지구 풍덕천로 76, 908동 1803호(풍덕천동, 용인수지신정마을9단지)"
    static let phone = "010-2375-5880"
}

// MARK: - 제공 기록

/// One day of handing my blurred position to one group: to whom, from when to
/// when, how often. Never where — the law's record leaves the position out.
struct ProvisionEntry: Codable, Equatable, Identifiable {
    struct Recipient: Codable, Hashable {
        var memberID: String
        var name: String
    }

    var day: String
    var groupCode: String
    var recipients: [Recipient]
    var firstAt: Date
    var lastAt: Date
    var count: Int
    /// What the server copy last had.
    var savedCount = 0
    var savedRecipients = 0

    var id: String { "\(groupCode)-\(day)" }

    static let recordType = "Provision"

    static func recordName(memberID: String, entryID: String) -> String {
        "provision-\(memberID)-\(entryID)"
    }
}

/// Six months of `ProvisionEntry`, one per group per day.
struct ProvisionLog: Codable, Equatable {
    private(set) var entries: [ProvisionEntry] = []

    static let keepDays = 183
    static let noticeInterval: TimeInterval = 30 * 24 * 60 * 60

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Adds one hand-over. True when somebody new received it or a new day began.
    @discardableResult
    mutating func note(groupCode: String, to recipients: [ProvisionEntry.Recipient],
                       at now: Date = Date(), calendar: Calendar = .current) -> Bool {
        let day = Self.dayKey(now, calendar: calendar)
        guard let index = entries.firstIndex(where: { $0.day == day && $0.groupCode == groupCode }) else {
            entries.append(ProvisionEntry(day: day, groupCode: groupCode, recipients: recipients,
                                          firstAt: now, lastAt: now, count: 1))
            return true
        }
        entries[index].lastAt = now
        entries[index].count += 1
        let known = Set(entries[index].recipients.map(\.memberID))
        let new = recipients.filter { !known.contains($0.memberID) }
        entries[index].recipients += new
        return !new.isEmpty
    }

    /// Entries the server copy is behind on. Today's is sent when it begins and
    /// when someone new appears, then once more when the day is over.
    func unsaved(at now: Date = Date(), calendar: Calendar = .current) -> [ProvisionEntry] {
        let today = Self.dayKey(now, calendar: calendar)
        return entries.filter {
            $0.savedCount == 0 || $0.savedRecipients != $0.recipients.count
                || ($0.day != today && $0.savedCount != $0.count)
        }
    }

    mutating func markSaved(_ saved: ProvisionEntry) {
        guard let index = entries.firstIndex(where: { $0.id == saved.id }) else { return }
        entries[index].savedCount = saved.count
        entries[index].savedRecipients = saved.recipients.count
    }

    /// Entries past the keeping period.
    func expired(at now: Date = Date()) -> [ProvisionEntry] {
        let limit = now.addingTimeInterval(-Double(Self.keepDays) * 86_400)
        return entries.filter { $0.lastAt < limit }
    }

    mutating func remove(_ gone: [ProvisionEntry]) {
        let ids = Set(gone.map(\.id))
        entries.removeAll { ids.contains($0.id) }
    }

    /// Names who received it since `date`, in the order they first did.
    func recipients(since date: Date) -> [String] {
        var seen = Set<String>(), names: [String] = []
        for entry in entries where entry.lastAt >= date {
            for person in entry.recipients where seen.insert(person.memberID).inserted {
                names.append(person.name.isEmpty ? String(localized: "친구") : person.name)
            }
        }
        return names
    }
}
