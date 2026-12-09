import Foundation

/// The times somebody in the group turned towards me, newest first.
///
/// A member's record only carries *when they last looked my way*, and a phone
/// that keeps facing me rewrites that time every few seconds. So every reading
/// within `mergeGap` of a look already kept stretches that look rather than
/// starting a new one: one long gaze is one line, not forty.
struct LookHistory: Codable, Equatable {

    struct Look: Codable, Equatable, Identifiable {
        var memberID: String
        var name: String
        var slot: Int
        /// When they first turned my way.
        var start: Date
        /// The last moment they were seen still turned my way.
        var end: Date

        var id: String { "\(memberID)-\(start.timeIntervalSince1970)" }
        var duration: TimeInterval { end.timeIntervalSince(start) }
    }

    static let mergeGap: TimeInterval = 120
    static let limit = 300

    private(set) var looks: [Look] = []

    /// Takes in what the group's records say. Returns true when anything changed.
    @discardableResult
    mutating func note(_ snapshots: [BeaconSnapshot], me memberID: String) -> Bool {
        var changed = false
        for snapshot in snapshots where snapshot.memberID != memberID {
            guard let at = snapshot.lastFaced(memberID) else { continue }
            changed = note(memberID: snapshot.memberID, name: snapshot.displayName,
                           slot: snapshot.slot, at: at) || changed
        }
        return changed
    }

    @discardableResult
    mutating func note(memberID: String, name: String, slot: Int, at: Date) -> Bool {
        if let index = looks.firstIndex(where: {
            $0.memberID == memberID
                && at >= $0.start.addingTimeInterval(-Self.mergeGap)
                && at <= $0.end.addingTimeInterval(Self.mergeGap)
        }) {
            var look = looks[index]
            let before = look
            look.start = min(look.start, at)
            look.end = max(look.end, at)
            if !name.isEmpty { look.name = name }
            guard look != before else { return false }
            looks[index] = look
        } else {
            looks.append(Look(memberID: memberID, name: name, slot: slot, start: at, end: at))
        }
        looks.sort { $0.start > $1.start }
        if looks.count > Self.limit { looks.removeLast(looks.count - Self.limit) }
        return true
    }

    /// Newest look, if any.
    var latest: Look? { looks.first }

    /// Looks that began today.
    func today(_ now: Date = Date(), calendar: Calendar = .current) -> [Look] {
        looks.filter { calendar.isDate($0.start, inSameDayAs: now) }
    }
}
