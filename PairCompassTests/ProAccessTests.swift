import XCTest
@testable import PairCompass

/// The money rules: what is sold, what unlocks, and that a bought Pro stays.
final class ProAccessTests: XCTestCase {

    func testGiftAndTipsAreNeverSoldAsPro() {
        let sold = Set(ProAccess.saleProductIDs)
        XCTAssertFalse(sold.contains(ProAccess.giftProductID), "Buying a gift would make the buyer Pro")
        XCTAssertTrue(sold.isDisjoint(with: ProAccess.tipProductIDs), "A tip would make the tipper Pro")

        let config = try! XCTUnwrap(PairCompassSpec.paywall)
        XCTAssertFalse(config.entitlementIDs.contains(ProAccess.giftProductID))
        XCTAssertTrue(config.entitlementIDs.isDisjoint(with: ProAccess.tipProductIDs))
    }

    func testGiftGrantsLifetime() {
        let gift = try! XCTUnwrap(PairCompassSpec.paywall?.gifts.first)
        XCTAssertEqual(gift.productID, ProAccess.giftProductID)
        XCTAssertEqual(gift.grantsProductID, ProAccess.lifetimeID)
        XCTAssertTrue(gift.sellsGifts)
    }

    func testEverythingFreeBeforeProStaysFree() {
        // Pro only ever holds features that did not exist before it.
        let gated = Set(ProFeature.allCases.map(\.rawValue))
        XCTAssertEqual(gated, ["looks.history", "looks.glance", "looks.widget", "groups.more", "distance.clock", "meetup.make"])
    }

    func testLifetimeLatchKeepsUnlessRefunded() {
        typealias E = LifetimeLatch.LatchEvidence
        XCTAssertTrue(LifetimeLatch.shouldKeep([]), "Offline or a fresh phone: keep")
        XCTAssertTrue(LifetimeLatch.shouldKeep([E(refunded: false)]))
        XCTAssertTrue(LifetimeLatch.shouldKeep([E(refunded: true), E(refunded: false)]), "Bought again after a refund")
        XCTAssertFalse(LifetimeLatch.shouldKeep([E(refunded: true)]), "Refunded: take it back")
    }
}
