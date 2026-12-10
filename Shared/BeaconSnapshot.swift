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
    /// A tap sent while facing someone: whom it is for, and when.
    var signalTo: String?
    var signalAt: Date?
    /// Only the group owner's beacon carries this: who was asked to leave
    /// (`GroupKick.Entry`, one string each). Owners are the only writers of
    /// their own record, so nobody else can add to it.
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
        // My own records name their creator "__defaultOwner__", not the account.
        let creator = record.creatorUserRecordID?.recordName
        account = creator == CKCurrentUserDefaultName ? nil : creator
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
