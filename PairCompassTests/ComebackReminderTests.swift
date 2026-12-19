import XCTest
@testable import PairCompass

/// 마주볼 시간 알림 — 오늘 그 시각이 지났으면 내일, 이름은 나침반에 보이는 사람이 먼저.
final class ComebackReminderTests: XCTestCase {
    func testNextFireIsTodayOrTomorrow() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let evening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 20))!
        let late = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 22))!
        XCTAssertEqual(ComebackReminder.nextFire(after: evening, minutes: 21 * 60, calendar: calendar),
                       calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 21)))
        XCTAssertEqual(ComebackReminder.nextFire(after: late, minutes: 21 * 60, calendar: calendar),
                       calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 21)))
    }

    func testNamesPreferThoseOnTheCompass() {
        XCTAssertEqual(ComebackReminder.names(members: ["지훈"], lastSeen: ["민지"]), ["지훈"])
        XCTAssertEqual(ComebackReminder.names(members: [], lastSeen: ["민지", ""]), ["민지"])
        XCTAssertTrue(ComebackReminder.names(members: [], lastSeen: []).isEmpty)
    }
}
