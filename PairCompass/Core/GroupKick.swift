import Foundation

/// Asking someone to leave a group.
///
/// The owner is whoever holds the front seat — the one who made the group,
/// or after they leave, the next in line. The list of who was asked to leave
/// rides on the owner's own beacon, which only the owner's iCloud account can
/// write, so nobody else can add to it.
///
/// A kicked person may come back with the code and be asked to leave again;
/// the third time, this group no longer lets them in.
enum GroupKick {
    static let banAfter = 3
    /// Plenty for four seats; the oldest fall off first.
    static let limit = 60
    /// A beacon written this soon after a kick still belongs to the kicked
    /// visit: the kicked phone needs a poll or two to notice and step out.
    static let grace: TimeInterval = 20

    struct Entry: Equatable {
        var memberID: String
        /// The kicked person's iCloud account, when known — a reinstall gives
        /// a new member ID but the same account.
        var account: String?
        var at: Date

        init(memberID: String, account: String?, at: Date) {
            self.memberID = memberID
            self.account = account?.isEmpty == true ? nil : account
            self.at = at
        }

        /// `memberID|account|seconds`, the form stored on the beacon.
        init?(_ raw: String) {
            let parts = raw.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3, !parts[0].isEmpty, let seconds = TimeInterval(parts[2]) else { return nil }
            self.init(memberID: parts[0], account: parts[1], at: Date(timeIntervalSince1970: seconds))
        }

        var raw: String { "\(memberID)|\(account ?? "")|\(Int(at.timeIntervalSince1970))" }

        func matches(memberID: String, account: String?) -> Bool {
            if self.memberID == memberID { return true }
            guard let account, !account.isEmpty else { return false }
            return self.account == account
        }
    }

    /// The front seat among everyone with a record, expired or not: an owner
    /// who closed the app for an hour is still the owner.
    static func ownerSlot(_ beacons: [BeaconSnapshot], mySlot: Int) -> Int {
        (beacons.map(\.slot) + [mySlot]).filter { $0 > 0 }.min() ?? mySlot
    }

    /// The owner's list, read from the owner's beacon only.
    static func entries(in beacons: [BeaconSnapshot], ownerSlot: Int) -> [Entry] {
        beacons.first { $0.slot == ownerSlot }?.kicks.compactMap(Entry.init) ?? []
    }

    static func count(memberID: String, account: String?, in entries: [Entry]) -> Int {
        entries.filter { $0.matches(memberID: memberID, account: account) }.count
    }

    static func isBanned(memberID: String, account: String?, in entries: [Entry]) -> Bool {
        count(memberID: memberID, account: account, in: entries) >= banAfter
    }

    /// Someone else's beacon that was written before they were asked to leave
    /// (give or take the grace) — the visit that was ended. A later visit shows.
    static func isKicked(_ beacon: BeaconSnapshot, by entries: [Entry]) -> Bool {
        entries.contains {
            $0.matches(memberID: beacon.memberID, account: beacon.account)
                && $0.at > beacon.updatedAt.addingTimeInterval(-grace)
        }
    }

    /// I was asked to leave after I joined.
    static func wasKicked(memberID: String, account: String?, joinedAt: Date?, by entries: [Entry]) -> Bool {
        entries.contains { $0.matches(memberID: memberID, account: account) && $0.at > (joinedAt ?? .distantPast) }
    }

    /// Adds one kick, keeping the list within `limit`.
    static func adding(_ entry: Entry, to raw: [String]) -> [String] {
        Array((raw + [entry.raw]).suffix(limit))
    }
}
