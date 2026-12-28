import CloudKit
import Foundation

/// 만나기 약속 — two people in a group agree to open the app at one moment and
/// face each other. It carries a time and two names, never a position.
///
/// There is one per pair per group: the record name comes from the two member
/// IDs, so both phones find it without a query, whichever seats they sit on.
/// A new promise is written over the last one once that is over.
struct Meetup: Codable, Equatable, Identifiable {

    enum State: String, Codable {
        /// 미체결: sent, not answered — they may not have seen it.
        case pending
        /// 체결: both said yes.
        case agreed
        /// Declined or called off by either side.
        case off
    }

    struct Person: Codable, Equatable {
        var memberID: String
        var name: String
        var slot: Int
    }

    var groupCode: String
    var from: Person
    var to: Person
    /// One moment in time; each phone shows it in its own time zone.
    var meetAt: Date
    var state: State = .pending
    /// Who changed it last, and when. The other one is notified.
    var changedBy: String
    var changedAt: Date

    var id: String { Self.recordName(groupCode: groupCode, from.memberID, to.memberID) }

    // MARK: Rules

    /// Meeting counts from ten minutes before until half an hour after.
    static let early: TimeInterval = 10 * 60
    static let late: TimeInterval = 30 * 60
    /// Between two reminders of one unanswered promise.
    static let remindAfter: TimeInterval = 60

    /// The first moment that can be picked: the start of tomorrow.
    static func earliest(after now: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: 1, to: today) ?? now.addingTimeInterval(86_400)
    }

    static func latest(after now: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .year, value: 1, to: now) ?? now.addingTimeInterval(365 * 86_400)
    }

    /// Tomorrow at nine in the evening.
    static func suggested(after now: Date = Date(), calendar: Calendar = .current) -> Date {
        let day = earliest(after: now, calendar: calendar)
        return calendar.date(bySettingHour: 21, minute: 0, second: 0, of: day) ?? day
    }

    /// Still worth showing. An unanswered one ends when its time comes.
    func isLive(at now: Date = Date()) -> Bool {
        switch state {
        case .off: return false
        case .pending: return now < meetAt
        case .agreed: return now < meetAt.addingTimeInterval(Self.late)
        }
    }

    func isTime(at now: Date = Date()) -> Bool {
        state == .agreed && now >= meetAt.addingTimeInterval(-Self.early)
            && now < meetAt.addingTimeInterval(Self.late)
    }

    /// How near I am to someone already waiting at the promised time, from
    /// how far I still have to turn: 0 with my back to them, 1 face to face.
    /// The last of the turn covers the most ground, like the last steps of a walk.
    static func approach(offAxis: Double) -> Double {
        let turned = 1 - min(max(offAxis, 0), 180) / 180
        return turned * turned
    }

    func partner(of memberID: String) -> Person { from.memberID == memberID ? to : from }

    /// They asked and I have not answered.
    func awaitsAnswer(from memberID: String) -> Bool {
        state == .pending && to.memberID == memberID
    }

    /// Only the one who was asked can say yes, and only in time.
    func accepted(by memberID: String, at now: Date = Date()) -> Meetup? {
        guard awaitsAnswer(from: memberID), isLive(at: now) else { return nil }
        return changed(to: .agreed, by: memberID, at: now)
    }

    /// Either side can call it off, answered or not.
    func calledOff(by memberID: String, at now: Date = Date()) -> Meetup? {
        guard isLive(at: now) else { return nil }
        return changed(to: .off, by: memberID, at: now)
    }

    func reminded(by memberID: String, at now: Date = Date()) -> Meetup? {
        guard state == .pending, from.memberID == memberID, isLive(at: now),
              now.timeIntervalSince(changedAt) >= Self.remindAfter else { return nil }
        return changed(to: .pending, by: memberID, at: now)
    }

    private func changed(to state: State, by memberID: String, at now: Date) -> Meetup {
        var next = self
        next.state = state
        next.changedBy = memberID
        next.changedAt = now
        return next
    }
}

// MARK: - CloudKit bridging

extension Meetup {

    static let recordType = "Meetup"
    /// The fields a push carries, so a tap opens the right person.
    static let payloadKeys = ["groupCode", "changedBy"]

    static func recordName(groupCode: String, _ one: String, _ other: String) -> String {
        "meetup-\(groupCode.uppercased())-" + [one, other].sorted().joined(separator: "-")
    }

    init?(record: CKRecord) {
        guard record.recordType == Self.recordType,
              let groupCode = record["groupCode"] as? String,
              let fromID = record["fromID"] as? String,
              let toID = record["toID"] as? String,
              let meetAt = record["meetAt"] as? Date,
              let state = (record["state"] as? String).flatMap(State.init),
              let changedAt = record["changedAt"] as? Date
        else { return nil }
        self.init(groupCode: groupCode,
                  from: Person(memberID: fromID, name: record["fromName"] as? String ?? "",
                               slot: record["fromSlot"] as? Int ?? 0),
                  to: Person(memberID: toID, name: record["toName"] as? String ?? "",
                             slot: record["toSlot"] as? Int ?? 0),
                  meetAt: meetAt, state: state,
                  changedBy: record["changedBy"] as? String ?? fromID,
                  changedAt: changedAt)
    }

    func apply(to record: CKRecord) {
        let isMine = from.memberID == changedBy
        record["groupCode"] = groupCode.uppercased() as CKRecordValue
        record["fromID"] = from.memberID as CKRecordValue
        record["fromName"] = from.name as CKRecordValue
        record["fromSlot"] = from.slot as CKRecordValue
        record["toID"] = to.memberID as CKRecordValue
        record["toName"] = to.name as CKRecordValue
        record["toSlot"] = to.slot as CKRecordValue
        record["meetAt"] = meetAt as CKRecordValue
        record["state"] = state.rawValue as CKRecordValue
        record["changedBy"] = changedBy as CKRecordValue
        record["changedAt"] = changedAt as CKRecordValue
        // What the other phone's subscription matches on, and whom its text names.
        record["changedByName"] = (isMine ? from.name : to.name) as CKRecordValue
        record["notifySlot"] = (isMine ? to.slot : from.slot) as CKRecordValue
    }
}
