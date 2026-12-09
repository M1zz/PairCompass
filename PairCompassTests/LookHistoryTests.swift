import XCTest
@testable import PairCompass

final class LookHistoryTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testOneLongGazeIsOneLook() {
        var history = LookHistory()
        // A facing phone rewrites its "last looked" time every few seconds.
        for second in stride(from: 0, through: 90, by: 4) {
            history.note(memberID: "a", name: "지수", slot: 2, at: start.addingTimeInterval(TimeInterval(second)))
        }
        XCTAssertEqual(history.looks.count, 1)
        XCTAssertEqual(history.looks[0].start, start)
        XCTAssertEqual(history.looks[0].duration, 88)
    }

    func testSeparateMomentsAreSeparateLooks() {
        var history = LookHistory()
        history.note(memberID: "a", name: "지수", slot: 2, at: start)
        history.note(memberID: "a", name: "지수", slot: 2, at: start.addingTimeInterval(3600))
        history.note(memberID: "b", name: "민준", slot: 3, at: start.addingTimeInterval(10))
        XCTAssertEqual(history.looks.count, 3)
        XCTAssertEqual(history.latest?.start, start.addingTimeInterval(3600), "Newest first")
    }

    func testSeeingTheSameTimeAgainChangesNothing() {
        var history = LookHistory()
        XCTAssertTrue(history.note(memberID: "a", name: "지수", slot: 2, at: start))
        XCTAssertFalse(history.note(memberID: "a", name: "지수", slot: 2, at: start))
    }

    func testOnlyLooksAtMeCount() {
        let me = "me"
        let atMe = BeaconSnapshot(groupCode: "ABCD2345", slot: 2, memberID: "a", displayName: "지수",
                                  coordinate: .init(latitude: 37, longitude: 127), updatedAt: start,
                                  lastFacingMemberID: me, lastFacingAt: start)
        let atSomeoneElse = BeaconSnapshot(groupCode: "ABCD2345", slot: 3, memberID: "b", displayName: "민준",
                                           coordinate: .init(latitude: 37, longitude: 127), updatedAt: start,
                                           lastFacingMemberID: "c", lastFacingAt: start)
        var history = LookHistory()
        history.note([atMe, atSomeoneElse], me: me)
        XCTAssertEqual(history.looks.map(\.memberID), ["a"])
    }

    func testHistoryIsCapped() {
        var history = LookHistory()
        for i in 0..<(LookHistory.limit + 20) {
            history.note(memberID: "a", name: "", slot: 1, at: start.addingTimeInterval(TimeInterval(i * 1000)))
        }
        XCTAssertEqual(history.looks.count, LookHistory.limit)
    }
}
