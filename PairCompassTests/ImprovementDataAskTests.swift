import XCTest
@testable import PairCompass

final class ImprovementDataAskTests: XCTestCase {
    func testAsksFromTheThirdLaunch() {
        XCTAssertFalse(ImprovementDataAsk.shouldAsk(launchCount: 2, asked: false, touchedSwitch: false))
        XCTAssertTrue(ImprovementDataAsk.shouldAsk(launchCount: 3, asked: false, touchedSwitch: false))
    }

    func testNeverAsksTwiceOrAfterTheSwitchWasUsed() {
        XCTAssertFalse(ImprovementDataAsk.shouldAsk(launchCount: 9, asked: true, touchedSwitch: false))
        XCTAssertFalse(ImprovementDataAsk.shouldAsk(launchCount: 9, asked: false, touchedSwitch: true))
    }
}
