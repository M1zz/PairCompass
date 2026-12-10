import XCTest
@testable import PairCompass

/// Rapid taps arrive as the same number of signals, and two signals crossing
/// on one line meet halfway.
final class SignalBurstTests: XCTestCase {

    func testOlderVersionsAreOneTap() {
        let tag = SignalTag.read("member-a")
        XCTAssertEqual(tag, SignalTag.Tag(to: "member-a"))
        XCTAssertEqual(SignalTag.newTaps(tag!, after: nil), 1)
    }

    func testFirstLookAtABurstPlaysAllOfIt() {
        let tag = SignalTag.read(SignalTag.make(to: "a", burst: 7, count: 5))!
        XCTAssertEqual(tag.to, "a")
        XCTAssertEqual(SignalTag.newTaps(tag, after: nil), 5)
    }

    func testLaterLookPlaysOnlyTheNewTaps() {
        let first = SignalTag.read(SignalTag.make(to: "a", burst: 7, count: 3))!
        let later = SignalTag.read(SignalTag.make(to: "a", burst: 7, count: 8))!
        XCTAssertEqual(SignalTag.newTaps(later, after: first), 5)
    }

    func testNewBurstStartsCountingAgain() {
        let old = SignalTag.read(SignalTag.make(to: "a", burst: 7, count: 9))!
        let fresh = SignalTag.read(SignalTag.make(to: "a", burst: 8, count: 4))!
        XCTAssertEqual(SignalTag.newTaps(fresh, after: old), 4)
    }

    func testSignalsSentAtOnceMeetHalfway() throws {
        let mine = SignalFlight(color: .blue, angle: 40, inbound: false)
        let theirs = SignalFlight(color: .orange, angle: 40, inbound: true)
        let meeting = try XCTUnwrap(SignalFlight.meeting(mine, theirs))
        XCTAssertGreaterThan(meeting.distance, 0.1)
        XCTAssertLessThan(meeting.distance, 0.9)
        XCTAssertLessThan(meeting.date.timeIntervalSinceNow, SignalFlight.travel)
    }

    func testTwoOfMineNeverMeet() {
        let a = SignalFlight(color: .blue, angle: 40, inbound: false)
        let b = SignalFlight(color: .blue, angle: 40, inbound: false)
        XCTAssertNil(SignalFlight.meeting(a, b))
    }
}
