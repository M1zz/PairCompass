import CoreLocation
import XCTest
@testable import PairCompass

final class GroupKickTests: XCTestCase {
    private func beacon(_ slot: Int, _ id: String, at: Date = Date(), kicks: [String] = [],
                        account: String? = nil) -> BeaconSnapshot {
        var b = BeaconSnapshot(groupCode: "TESTCODE", slot: slot, memberID: id, displayName: id,
                               coordinate: CLLocationCoordinate2D(latitude: 37, longitude: 127),
                               updatedAt: at, kicks: kicks)
        b.account = account
        return b
    }

    func testOwnerIsFrontSeat() {
        XCTAssertEqual(GroupKick.ownerSlot([beacon(2, "b"), beacon(1, "a")], mySlot: 3), 1)
        // The maker left: the next in line owns it.
        XCTAssertEqual(GroupKick.ownerSlot([beacon(3, "c"), beacon(2, "b")], mySlot: 4), 2)
        XCTAssertEqual(GroupKick.ownerSlot([], mySlot: 1), 1)
    }

    func testOnlyOwnersListCounts() {
        let kick = GroupKick.Entry(memberID: "c", account: nil, at: Date()).raw
        // Someone who is not the owner cannot kick by writing a list on their own beacon.
        let beacons = [beacon(1, "a"), beacon(2, "b", kicks: [kick, kick, kick])]
        XCTAssertTrue(GroupKick.entries(in: beacons, ownerSlot: 1).isEmpty)
        XCTAssertEqual(GroupKick.entries(in: beacons, ownerSlot: 2).count, 3)
    }

    func testThirdKickBans() {
        var raw: [String] = []
        for n in 1...2 {
            raw = GroupKick.adding(.init(memberID: "c", account: "acc", at: Date()), to: raw)
            XCTAssertFalse(GroupKick.isBanned(memberID: "c", account: nil, in: raw.compactMap(GroupKick.Entry.init)), "\(n)")
        }
        raw = GroupKick.adding(.init(memberID: "c", account: "acc", at: Date()), to: raw)
        let entries = raw.compactMap(GroupKick.Entry.init)
        XCTAssertTrue(GroupKick.isBanned(memberID: "c", account: nil, in: entries))
        // A reinstall gives a new member ID but the same iCloud account.
        XCTAssertTrue(GroupKick.isBanned(memberID: "c2", account: "acc", in: entries))
        XCTAssertFalse(GroupKick.isBanned(memberID: "d", account: "other", in: entries))
    }

    func testKickEndsThatVisitOnly() {
        let kickedAt = Date()
        let entries = [GroupKick.Entry(memberID: "c", account: nil, at: kickedAt)]
        XCTAssertTrue(GroupKick.isKicked(beacon(3, "c", at: kickedAt.addingTimeInterval(-60)), by: entries))
        XCTAssertFalse(GroupKick.isKicked(beacon(3, "c", at: kickedAt.addingTimeInterval(120)), by: entries))
        XCTAssertTrue(GroupKick.wasKicked(memberID: "c", account: nil,
                                          joinedAt: kickedAt.addingTimeInterval(-300), by: entries))
        // Came back with the code after the kick: in again.
        XCTAssertFalse(GroupKick.wasKicked(memberID: "c", account: nil,
                                           joinedAt: kickedAt.addingTimeInterval(60), by: entries))
    }

    func testEntryRoundTrip() {
        let entry = GroupKick.Entry(memberID: "m", account: nil, at: Date(timeIntervalSince1970: 1_000))
        XCTAssertEqual(GroupKick.Entry(entry.raw), entry)
        XCTAssertEqual(GroupKick.adding(entry, to: Array(repeating: entry.raw, count: 80)).count, GroupKick.limit)
    }
}
