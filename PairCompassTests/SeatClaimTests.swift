import CloudKit
import CoreLocation
import XCTest
@testable import PairCompass

/// A seat is one record, so two people on one seat overwrite each other and
/// their names swap on everyone else's phone. These pin down when a seat
/// counts as taken.
final class SeatClaimTests: XCTestCase {

    private func claim(_ slot: Int, _ id: String, ago: TimeInterval = 0, located: Bool = true) -> SeatClaim {
        SeatClaim(slot: slot, memberID: id, updatedAt: Date().addingTimeInterval(-ago), hasLocation: located)
    }

    /// The report: 리이오 switched sharing off, 젠 joined and got 리이오's seat.
    func testSharingOffStillHoldsTheSeat() {
        let claims = [claim(1, "owner"), claim(2, "leeo", ago: 3600, located: false)]
        XCTAssertEqual(SeatClaim.freeSlot(in: claims, for: "zen"), 3)
    }

    /// Closing the app for the evening used to free the seat after 15 minutes.
    func testQuietMemberKeepsTheSeatForDays() {
        let claims = [claim(1, "owner"), claim(2, "leeo", ago: 3 * 24 * 3600)]
        XCTAssertEqual(SeatClaim.freeSlot(in: claims, for: "zen"), 3)
    }

    func testSeatComesFreeAfterAWeek() {
        let claims = [claim(1, "owner"), claim(2, "gone", ago: 8 * 24 * 3600)]
        XCTAssertEqual(SeatClaim.freeSlot(in: claims, for: "zen"), 2)
    }

    func testKickedMembersSeatIsFree() {
        let claims = [claim(1, "owner"), claim(2, "kicked")]
        XCTAssertEqual(SeatClaim.freeSlot(in: claims, for: "zen", released: ["kicked"]), 2)
    }

    func testFrontSeatIsOfferedLast() {
        XCTAssertEqual(SeatClaim.freeSlot(in: [], for: "first"), 1)
        XCTAssertEqual(SeatClaim.freeSlot(in: [claim(3, "a"), claim(4, "b"), claim(2, "c")], for: "d"), 1)
    }

    func testFullGroup() {
        let claims = (1...4).map { claim($0, "m\($0)", located: $0 % 2 == 0) }
        XCTAssertNil(SeatClaim.freeSlot(in: claims, for: "new"))
    }

    func testMyOwnSeatIsNotTakenFromMe() {
        XCTAssertFalse(SeatClaim.isTaken(2, in: [claim(2, "me")], from: "me"))
        XCTAssertTrue(SeatClaim.isTaken(2, in: [claim(2, "other")], from: "me"))
        XCTAssertFalse(SeatClaim.isTaken(2, in: [claim(2, "other", ago: 8 * 24 * 3600)], from: "me"))
    }

    // MARK: - Writing a seat

    private func record(owner: String, ago: TimeInterval) -> CKRecord {
        let record = CKRecord(recordType: BeaconSnapshot.recordType)
        record["memberID"] = owner as CKRecordValue
        record["updatedAt"] = Date().addingTimeInterval(-ago) as CKRecordValue
        return record
    }

    func testNeverWritesOverSomeoneHoldingTheSeat() {
        XCTAssertFalse(SeatClaim.mayWrite(record(owner: "leeo", ago: 3600), as: "zen"))
        XCTAssertTrue(SeatClaim.mayWrite(record(owner: "zen", ago: 3600), as: "zen"))
        XCTAssertTrue(SeatClaim.mayWrite(record(owner: "gone", ago: 8 * 24 * 3600), as: "zen"))
    }

    func testSeatHoldCarriesNoPosition() {
        let hold = BeaconSnapshot.seatHold(groupCode: "ABCDEFGH", slot: 2, memberID: "leeo",
                                           displayName: "리이오", kicks: [])
        let record = CKRecord(recordType: BeaconSnapshot.recordType)
        record["latitude"] = 37.5 as CKRecordValue
        record["longitude"] = 127.0 as CKRecordValue
        hold.apply(to: record)
        XCTAssertNil(record["latitude"])
        XCTAssertNil(record["longitude"])
        // Invisible as a beacon (old builds and the widget see an empty seat)…
        XCTAssertNil(BeaconSnapshot(record: record))
        // …but still a claim on the seat.
        let claim = SeatClaim(record: record)
        XCTAssertEqual(claim?.memberID, "leeo")
        XCTAssertEqual(claim?.slot, 2)
        XCTAssertEqual(claim?.hasLocation, false)
    }

    // MARK: - Telling old builds apart

    func testRecordsCarryTheBuildThatWroteThem() {
        let beacon = BeaconSnapshot(groupCode: "ABCDEFGH", slot: 2, memberID: "zen", displayName: "젠",
                                    coordinate: CLLocationCoordinate2D(latitude: 37, longitude: 127),
                                    updatedAt: Date())
        let record = CKRecord(recordType: BeaconSnapshot.recordType)
        beacon.apply(to: record)
        XCTAssertNotNil(BeaconSnapshot(record: record)?.appBuild)

        // What 2026.50.9 and earlier write: no build at all.
        record["appBuild"] = nil
        XCTAssertNil(BeaconSnapshot(record: record)?.appBuild)
    }
}
