import CloudKit
import CoreLocation
import Foundation

/// One member's last known position, and whom they are facing right now.
/// This is the only payload that ever travels between the phones.
///
/// A group is four fixed seats, so a record name is derivable
/// (`beacon-<GROUP>-<slot>`) and reading the whole group is four
/// `recordID` fetches — no queryable index to configure in CloudKit.
struct BeaconSnapshot: Equatable, Identifiable {
    var groupCode: String
    /// 1...4. Also decides the arrow colour on every device.
    var slot: Int
    /// Stable per install, so a member can reclaim their own seat after a restart.
    var memberID: String
    var displayName: String
    /// Deliberately blurred before it leaves the phone — see `Geo.blurred`.
    var latitude: CLLocationDegrees
    var longitude: CLLocationDegrees
    var updatedAt: Date
    /// The member this person is turned towards at `updatedAt`, if anyone.
    var facingMemberID: String?
    /// Whom this person last turned towards, and when — kept after they turn
    /// away, so the other side can see "they looked my way 5 minutes ago".
    var lastFacingMemberID: String?
    var lastFacingAt: Date?
    /// A tap sent while facing someone, and when.
    /// Who my last signal went to, with which burst it belongs to and how
    /// many taps that burst has so far: `memberID#burst:count`. A burst sent
    /// between two looks of theirs still lands as a burst. A bare member ID
    /// (older versions) is one tap.
    var signalTo: String?
    var signalAt: Date?
    /// Only the group owner's beacon carries this: who was asked to leave
    /// (`GroupKick.Entry`, one string each). The app only ever writes its own
    /// seat, but CloudKit lets any signed-in member write any seat (so an
    /// abandoned one can be taken over), so this list is not tamper-proof.
    var kicks: [String] = []
    /// The iCloud account that wrote this record. Read only; survives a reinstall,
    /// so a kick sticks to the person rather than to one install.
    var account: String?

    var id: String { "\(groupCode)-\(slot)" }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Nobody has refreshed this in a while: the arrow is drawn grey.
    var isStale: Bool {
        Date().timeIntervalSince(updatedAt) > 180
    }

    /// After this long the seat is treated as abandoned and can be reused.
    var isExpired: Bool {
        Date().timeIntervalSince(updatedAt) > 900
    }

    /// True while this person is turned towards `memberID`. A facing phone
    /// republishes every few seconds, so an old record means they turned away
    /// or closed the app.
    func isFacing(_ memberID: String) -> Bool {
        facingMemberID == memberID && Date().timeIntervalSince(updatedAt) < 12
    }

    init(groupCode: String,
         slot: Int,
         memberID: String,
         displayName: String,
         coordinate: CLLocationCoordinate2D,
         updatedAt: Date,
         facingMemberID: String? = nil,
         lastFacingMemberID: String? = nil,
         lastFacingAt: Date? = nil,
         signalTo: String? = nil,
         signalAt: Date? = nil,
         kicks: [String] = []) {
        self.groupCode = groupCode
        self.slot = slot
        self.memberID = memberID
        self.displayName = displayName
        self.latitude = coordinate.latitude
        self.longitude = coordinate.longitude
        self.updatedAt = updatedAt
        self.facingMemberID = facingMemberID
        self.lastFacingMemberID = lastFacingMemberID
        self.lastFacingAt = lastFacingAt
        self.signalTo = signalTo
        self.signalAt = signalAt
        self.kicks = kicks
    }

    /// When this person last turned towards `memberID`, if they ever did.
    func lastFaced(_ memberID: String) -> Date? {
        lastFacingMemberID == memberID ? lastFacingAt : nil
    }
}

// MARK: - CloudKit bridging

extension BeaconSnapshot {

    static let recordType = "Beacon"

    static func recordName(groupCode: String, slot: Int) -> String {
        "beacon-\(groupCode.uppercased())-\(slot)"
    }

    init?(record: CKRecord) {
        guard record.recordType == Self.recordType,
              let latitude = record["latitude"] as? Double,
              let longitude = record["longitude"] as? Double,
              let updatedAt = record["updatedAt"] as? Date
        else { return nil }

        self.init(groupCode: record["groupCode"] as? String ?? "",
                  slot: (record["slot"] as? Int) ?? 1,
                  memberID: record["memberID"] as? String ?? "",
                  displayName: record["displayName"] as? String ?? "",
                  coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                  updatedAt: updatedAt,
                  facingMemberID: record["facingMemberID"] as? String,
                  lastFacingMemberID: record["lastFacingMemberID"] as? String,
                  lastFacingAt: record["lastFacingAt"] as? Date,
                  signalTo: record["signalTo"] as? String,
                  signalAt: record["signalAt"] as? Date,
                  kicks: record["kicks"] as? [String] ?? [])
        // Whoever wrote it last, not whoever made it: a seat record outlives its
        // first sitter, and the creator can be someone else entirely. Kicks are
        // matched on this, so the creator would send the wrong person out.
        // My own writes come back as "__defaultOwner__", not the account.
        let writer = record.lastModifiedUserRecordID?.recordName
        account = writer == CKCurrentUserDefaultName ? nil : writer
    }

    func apply(to record: CKRecord) {
        record["groupCode"] = groupCode as CKRecordValue
        record["slot"] = slot as CKRecordValue
        record["memberID"] = memberID as CKRecordValue
        record["displayName"] = displayName as CKRecordValue
        record["latitude"] = latitude as CKRecordValue
        record["longitude"] = longitude as CKRecordValue
        record["updatedAt"] = updatedAt as CKRecordValue
        record["facingMemberID"] = facingMemberID as CKRecordValue?
        record["lastFacingMemberID"] = lastFacingMemberID as CKRecordValue?
        record["lastFacingAt"] = lastFacingAt as CKRecordValue?
        record["signalTo"] = signalTo as CKRecordValue?
        record["signalAt"] = signalAt as CKRecordValue?
        // An empty list is left out, so a record without kicks stays as it was.
        record["kicks"] = kicks.isEmpty ? nil : kicks as CKRecordValue
    }

    /// A whole group is four fetches by record name — no query, no index.
    static func recordIDs(groupCode: String) -> [CKRecord.ID] {
        GroupSlot.all.map { CKRecord.ID(recordName: recordName(groupCode: groupCode, slot: $0)) }
    }

    /// Everyone on the air in a group. An empty seat is simply missing.
    static func fetchGroup(code: String, from database: CKDatabase) async throws -> [BeaconSnapshot] {
        let results = try await database.records(for: recordIDs(groupCode: code))
        return results.values
            .compactMap { try? $0.get() }
            .compactMap(BeaconSnapshot.init(record:))
            .sorted { $0.slot < $1.slot }
    }

    /// Fields newer than the first schema, newest first. If production does not
    /// have a group yet, a save is retried without it rather than failing:
    /// losing a signal or the look trail is fine, losing the beacon is not.
    static let optionalKeyGroups: [[String]] = [
        ["signalTo", "signalAt", "kicks"],
        ["lastFacingMemberID", "lastFacingAt"],
    ]
}

/// The `signalTo` field: who a signal is for, which burst, and the taps in
/// that burst so far.
enum SignalTag {
    struct Tag: Equatable {
        var to: String
        var burst: Int?
        var count: Int?
    }

    static func make(to memberID: String, burst: Int, count: Int) -> String {
        "\(memberID)#\(burst):\(count)"
    }

    static func read(_ raw: String?) -> Tag? {
        guard let raw, !raw.isEmpty else { return nil }
        let parts = raw.split(separator: "#", maxSplits: 1).map(String.init)
        guard parts.count > 1 else { return Tag(to: parts[0]) }
        let numbers = parts[1].split(separator: ":").map { Int($0) }
        guard numbers.count == 2, let burst = numbers[0], let count = numbers[1] else { return Tag(to: parts[0]) }
        return Tag(to: parts[0], burst: burst, count: count)
    }

    /// How many taps to play for a tag, given the last one seen from that sender.
    static func newTaps(_ tag: Tag, after previous: Tag?) -> Int {
        guard let count = tag.count else { return 1 }
        if let previous, previous.burst == tag.burst, let seen = previous.count {
            return max(count - seen, 1)
        }
        return max(count, 1)
    }
}
