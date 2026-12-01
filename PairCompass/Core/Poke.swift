import CloudKit
import Foundation

/// "콕 찌르기" — a nudge that reaches someone whose app is not open.
///
/// This is the one thing polling cannot do. Everything else in the app happens
/// while both phones have the app in front of them; the poke exists precisely
/// for the moment when the other person has not opened it yet, which is the
/// failure that actually ruins a meetup. Distance is irrelevant to it: the
/// message goes over the internet, not over a radio, so ten metres and ten
/// kilometres cost the same.
struct Poke: Equatable {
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

    /// One record per direction per group, reused forever. Sending again just
    /// bumps `sentAt`, and the subscription fires on updates as well as on
    /// creation — so a repeat poke still pushes, and the public database never
    /// fills up with one record per tap.
    static func recordName(groupCode: String, fromSlot: Int, toSlot: Int) -> String {
        "poke-\(groupCode.uppercased())-\(fromSlot)-\(toSlot)"
    }

    /// The fields CloudKit puts in the push payload, so the tap can be routed
    /// to the right person without a fetch.
    static let payloadKeys = ["groupCode", "fromSlot", "fromName"]

    init?(record: CKRecord) {
        guard record.recordType == Self.recordType,
              let sentAt = record["sentAt"] as? Date
        else { return nil }
        self.init(groupCode: record["groupCode"] as? String ?? "",
                  fromSlot: (record["fromSlot"] as? Int) ?? 0,
                  toSlot: (record["toSlot"] as? Int) ?? 0,
                  fromName: record["fromName"] as? String ?? "친구",
                  sentAt: sentAt)
    }

    /// Rebuilds a poke from the fields CloudKit attaches to the push itself.
    /// `toSlot` is implied — the subscription only ever matches my own seat.
    init?(pushFields fields: [String: Any], toSlot: Int) {
        guard let groupCode = fields["groupCode"] as? String else { return nil }
        self.init(groupCode: groupCode,
                  fromSlot: (fields["fromSlot"] as? NSNumber)?.intValue ?? 0,
                  toSlot: toSlot,
                  fromName: fields["fromName"] as? String ?? "친구",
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
