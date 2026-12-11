import XCTest
@testable import PairCompass

/// The calls widget keeps every call once, newest first, and forgets old ones.
final class CallHistoryTests: XCTestCase {

    private func call(_ kind: CallHistory.Call.Kind, _ slot: Int, _ ago: TimeInterval, now: Date) -> CallHistory.Call {
        CallHistory.Call(kind: kind, fromSlot: slot, name: "지훈", at: now.addingTimeInterval(-ago))
    }

    func testSameCallReadTwiceIsKeptOnce() {
        let now = Date()
        var history = CallHistory()
        XCTAssertTrue(history.note([call(.invite, 2, 60, now: now)], now: now))
        XCTAssertFalse(history.note([call(.invite, 2, 60, now: now)], now: now))
        XCTAssertEqual(history.calls.count, 1)
    }

    func testNewestFirstAndBothKinds() {
        let now = Date()
        var history = CallHistory()
        history.note([call(.invite, 2, 3600, now: now)], now: now)
        history.note([call(.glance, 3, 60, now: now), call(.invite, 2, 30, now: now)], now: now)
        XCTAssertEqual(history.calls.map(\.kind), [.invite, .glance, .invite])
        XCTAssertEqual(history.latest?.fromSlot, 2)
    }

    func testOldCallsAreNotNews() {
        let now = Date()
        var history = CallHistory()
        XCTAssertFalse(history.note([call(.invite, 2, CallHistory.maxAge + 60, now: now)], now: now))
        XCTAssertTrue(history.calls.isEmpty)
    }

    func testSurvivesTheAppGroupRoundTrip() throws {
        let now = Date()
        var history = CallHistory()
        history.note([call(.glance, 4, 10, now: now)], now: now)
        let data = try JSONEncoder().encode(history)
        XCTAssertEqual(try JSONDecoder().decode(CallHistory.self, from: data), history)
    }
}
