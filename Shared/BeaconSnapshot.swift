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
    /// False for a seat hold: sharing is off, so the record keeps my seat and
    /// my name but no position. Such a record never becomes a `BeaconSnapshot`
    /// when read back — it only shows up as a `SeatClaim`.
    var hasLocation = true
    /// The build that wrote this record. Nil from builds up to 2026.50.9, which
    /// do not write it — that is how an old app in the group is recognised.
    var appBuild: Int?

    /// This app's build number, written on every record it saves.
    static var currentBuild: Int? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init)
    }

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

    /// My seat while sharing is off: who sits here, nothing about where.
    static func seatHold(groupCode: String, slot: Int, memberID: String,
                         displayName: String, kicks: [String]) -> BeaconSnapshot {
        var hold = BeaconSnapshot(groupCode: groupCode, slot: slot, memberID: memberID,
                                  displayName: displayName,
                                  coordinate: CLLocationCoordinate2D(latitude: 0, longitude: 0),
                                  updatedAt: Date(), kicks: kicks)
        hold.hasLocation = false
        return hold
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
              let updatedAt = record["updatedAt"] as? Date,
              // A position is kept for a week at most. An older one is not shown
              // while it waits to be cleared (`clearOldLocation`).
              SeatClaim.holds(updatedAt: updatedAt)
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
        appBuild = record["appBuild"] as? Int
        let writer = record.lastModifiedUserRecordID?.recordName
        account = writer == CKCurrentUserDefaultName ? nil : writer
    }

    func apply(to record: CKRecord) {
        record["groupCode"] = groupCode as CKRecordValue
        record["slot"] = slot as CKRecordValue
        record["memberID"] = memberID as CKRecordValue
        record["displayName"] = displayName as CKRecordValue
        // A seat hold clears the position. Builds up to 2026.50.9 cannot read
        // a record without one, so to them the seat looks empty, as it always
        // did while sharing was off.
        record["latitude"] = hasLocation ? latitude as CKRecordValue : nil
        record["longitude"] = hasLocation ? longitude as CKRecordValue : nil
        record["updatedAt"] = updatedAt as CKRecordValue
        record["facingMemberID"] = facingMemberID as CKRecordValue?
        record["lastFacingMemberID"] = lastFacingMemberID as CKRecordValue?
        record["lastFacingAt"] = lastFacingAt as CKRecordValue?
        record["signalTo"] = signalTo as CKRecordValue?
        record["signalAt"] = signalAt as CKRecordValue?
        // An empty list is left out, so a record without kicks stays as it was.
        record["kicks"] = kicks.isEmpty ? nil : kicks as CKRecordValue
        record["appBuild"] = Self.currentBuild as CKRecordValue?
    }

    /// A whole group is four fetches by record name — no query, no index.
    static func recordIDs(groupCode: String) -> [CKRecord.ID] {
        GroupSlot.all.map { CKRecord.ID(recordName: recordName(groupCode: groupCode, slot: $0)) }
    }

    /// Everyone on the air in a group. An empty seat is simply missing.
    static func fetchGroup(code: String, from database: CKDatabase) async throws -> [BeaconSnapshot] {
        try await fetchGroupState(code: code, from: database).beacons
    }

    /// The same four fetches, read twice: who is on the air, and who holds
    /// which seat — sharing off included.
    static func fetchGroupState(code: String, from database: CKDatabase) async throws -> GroupState {
        let results = try await database.records(for: recordIDs(groupCode: code))
        let records = results.values.compactMap { try? $0.get() }
        // Nothing read is only "nobody here" when every seat is really absent:
        // a seat that failed to load must not look like a code no one uses.
        if records.isEmpty {
            for case .failure(let error) in results.values where (error as? CKError)?.code != .unknownItem { throw error }
        }
        return GroupState(beacons: records.compactMap(BeaconSnapshot.init(record:)).sorted { $0.slot < $1.slot },
                          claims: records.compactMap(SeatClaim.init(record:)).sorted { $0.slot < $1.slot })
    }

    /// Fields newer than the first schema, newest first. If production does not
    /// have a group yet, a save is retried without it rather than failing:
    /// losing a signal or the look trail is fine, losing the beacon is not.
    static let optionalKeyGroups: [[String]] = [
        ["appBuild"],
        ["signalTo", "signalAt", "kicks"],
        ["lastFacingMemberID", "lastFacingAt"],
    ]
}

// MARK: - Seats

/// One group as fetched: the people on the air, and every seat that is taken.
struct GroupState: Equatable {
    var beacons: [BeaconSnapshot]
    var claims: [SeatClaim]
}

/// Who sits on a seat, whether or not they are sharing right now.
///
/// A seat is a record name, so two people on one seat write one record and
/// everyone else sees the name flip between them. A seat therefore stays its
/// sitter's for a week after their last word — sharing off, app closed for the
/// night or not — and is never written over while it does.
struct SeatClaim: Equatable {
    var slot: Int
    var memberID: String
    var displayName: String
    var updatedAt: Date
    var hasLocation: Bool

    /// How long a seat is kept for someone who has gone quiet.
    static let holdDuration: TimeInterval = 7 * 24 * 60 * 60

    /// Still this person's seat. After this, it can be taken over.
    var holdsSeat: Bool { Self.holds(updatedAt: updatedAt) }

    static func holds(updatedAt: Date, now: Date = Date()) -> Bool {
        now.timeIntervalSince(updatedAt) < holdDuration
    }

    init(slot: Int, memberID: String, displayName: String = "", updatedAt: Date, hasLocation: Bool = true) {
        self.slot = slot
        self.memberID = memberID
        self.displayName = displayName
        self.updatedAt = updatedAt
        self.hasLocation = hasLocation
    }

    init?(record: CKRecord) {
        guard record.recordType == BeaconSnapshot.recordType,
              let updatedAt = record["updatedAt"] as? Date
        else { return nil }
        self.init(slot: (record["slot"] as? Int) ?? 1,
                  memberID: record["memberID"] as? String ?? "",
                  displayName: record["displayName"] as? String ?? "",
                  updatedAt: updatedAt,
                  hasLocation: record["latitude"] is Double && record["longitude"] is Double)
    }

    /// May `memberID` write this seat's record? Only if it is theirs already,
    /// or its sitter has been gone longer than a seat is held.
    static func mayWrite(_ record: CKRecord, as memberID: String) -> Bool {
        let owner = record["memberID"] as? String ?? ""
        if owner.isEmpty || owner == memberID { return true }
        guard let updatedAt = record["updatedAt"] as? Date else { return true }
        return !holds(updatedAt: updatedAt)
    }

    /// The seat a newcomer — or someone who lost theirs — should take: the first
    /// one nobody else holds. The front seat is the owner's, so in a group that
    /// already has people it is offered last. `released` are members the owner
    /// sent out; their seats count as free.
    static func freeSlot(in claims: [SeatClaim], for memberID: String,
                         released: Set<String> = []) -> Int? {
        let held = Set(claims.filter {
            $0.memberID != memberID && $0.holdsSeat && !released.contains($0.memberID)
        }.map(\.slot))
        let others = claims.contains { $0.memberID != memberID }
        let order = others ? Array(GroupSlot.all.dropFirst()) + [GroupSlot.all[0]] : GroupSlot.all
        return order.first { !held.contains($0) }
    }

    /// Someone else holds `slot`: I have lost it and must move.
    static func isTaken(_ slot: Int, in claims: [SeatClaim], from memberID: String) -> Bool {
        claims.contains { $0.slot == slot && $0.memberID != memberID && $0.holdsSeat }
    }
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
