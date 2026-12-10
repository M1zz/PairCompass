import CoreLocation
import SwiftUI
import XCTest
@testable import PairCompass

/// Up close the arrow is still drawn, and facing is easy rather than impossible.
final class CloseFacingTests: XCTestCase {
    private func member(distance: CLLocationDistance) -> AppModel.Member {
        let snapshot = BeaconSnapshot(groupCode: "TESTCODE", slot: 2, memberID: "b", displayName: "b",
                                      coordinate: CLLocationCoordinate2D(latitude: 37, longitude: 127),
                                      updatedAt: Date())
        return AppModel.Member(snapshot: snapshot, color: .orange, distance: distance, needleAngle: 30,
                               isFacingMe: false, directionFloor: Geo.fineDirectionFloor + 30)
    }

    func testCloseIsRoughButGenerous() {
        let close = member(distance: 15)
        XCTAssertTrue(close.isRoughDirection)
        XCTAssertEqual(close.directionSlack, AppModel.Member.closeSlack)
    }

    func testFarStaysStrict() {
        let far = member(distance: 3_000)
        XCTAssertFalse(far.isRoughDirection)
        XCTAssertLessThanOrEqual(far.directionSlack, 15)
    }
}
