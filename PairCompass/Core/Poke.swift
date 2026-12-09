import CloudKit
import Foundation

/// "마주보자" — an invitation that reaches someone whose app is not open.
///
/// Facing each other only works while both phones have the app in front of
/// them, so this is the one thing polling cannot do: it rings the other phone
/// and says "I'm turned towards you — turn towards me".
struct Poke: Equatable {

    /// 마주보자 asks them to turn to me; 보고 있어요 tells them I already am.
    enum Kind: String, CaseIterable, Codable {
        case invite
        case glance
    }

    var kind: Kind = .invite
    var groupCode: String
    /// The seat that sent it, 1...4.
    var fromSlot: Int
    /// The seat it is addressed to. This is what the recipient subscribes on.
    var toSlot: Int
    var fromName: String
    var sentAt: Date

    /// A poke is only worth acting on while it is recent. An old one arriving
    /// late (the phone was off) should not hijack the screen.
    var isFresh: Bool {
        Date().timeIntervalSince(sentAt) < 300
    }
}

// MARK: - CloudKit bridging

extension Poke {

    static let recordType = "Poke"

    /// A separate record type, so each kind has its own subscription and its own
    /// notification text without a server composing anything.
    static func recordType(for kind: Kind) -> String {
        kind == .invite ? "Poke" : "Glance"
    }

    /// One record per direction per group, reused forever. Sending again just
    /// bumps `sentAt`, and the subscription fires on updates as well as on
    /// creation — so a repeat poke still pushes, and the public database never
    /// fills up with one record per tap.
    static func recordName(kind: Kind = .invite, groupCode: String, fromSlot: Int, toSlot: Int) -> String {
        let prefix = kind == .invite ? "poke" : "glance"
        return "\(prefix)-\(groupCode.uppercased())-\(fromSlot)-\(toSlot)"
    }

    /// The fields CloudKit puts in the push payload, so the tap can be routed
    /// to the right person without a fetch.
    static let payloadKeys = ["groupCode", "fromSlot", "fromName"]

    init?(record: CKRecord) {
        guard let kind = Kind.allCases.first(where: { Self.recordType(for: $0) == record.recordType }),
              let sentAt = record["sentAt"] as? Date
        else { return nil }
        self.init(kind: kind,
                  groupCode: record["groupCode"] as? String ?? "",
                  fromSlot: (record["fromSlot"] as? Int) ?? 0,
                  toSlot: (record["toSlot"] as? Int) ?? 0,
                  fromName: record["fromName"] as? String ?? String(localized: "친구"),
                  sentAt: sentAt)
    }

    /// Rebuilds a poke from the fields CloudKit attaches to the push itself.
    /// `toSlot` is implied — the subscription only ever matches my own seat.
    init?(pushFields fields: [String: Any], toSlot: Int) {
        guard let groupCode = fields["groupCode"] as? String else { return nil }
        self.init(groupCode: groupCode,
                  fromSlot: (fields["fromSlot"] as? NSNumber)?.intValue ?? 0,
                  toSlot: toSlot,
                  fromName: fields["fromName"] as? String ?? String(localized: "친구"),
                  sentAt: Date())
    }

    func apply(to record: CKRecord) {
        record["groupCode"] = groupCode as CKRecordValue
        record["fromSlot"] = fromSlot as CKRecordValue
        record["toSlot"] = toSlot as CKRecordValue
        record["fromName"] = fromName as CKRecordValue
        record["sentAt"] = sentAt as CKRecordValue
    }
}
