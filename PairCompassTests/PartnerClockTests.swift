import CoreLocation
import XCTest
@testable import PairCompass

final class PartnerClockTests: XCTestCase {
    private let seoul = TimeZone(identifier: "Asia/Seoul")!
    private let paris = TimeZone(identifier: "Europe/Paris")!
    private let english = Locale(identifier: "en_US")

    /// 2026-12-24 20:30 in Seoul, 12:30 the same day in Paris.
    private let evening = ISO8601DateFormatter().date(from: "2026-12-24T11:30:00Z")!

    func testShowsTheirClock() throws {
        let text = try XCTUnwrap(PartnerClock.text(at: evening, there: paris, here: seoul, locale: english))
        XCTAssertTrue(text.contains("12:30"), text)
        XCTAssertFalse(text.contains("Thu"), text)
    }

    /// 05:00 on the 25th in Seoul is still the evening of the 24th in Paris.
    func testNamesTheDayWhenItIsAnotherDayThere() throws {
        let dawn = evening.addingTimeInterval(8.5 * 3600)
        let text = try XCTUnwrap(PartnerClock.text(at: dawn, there: paris, here: seoul, locale: english))
        XCTAssertTrue(text.contains("Thu") && text.contains("9:00"), text)
    }

    /// Another zone with the same clock (Tokyo) needs no line.
    func testSameClockShowsNothing() {
        XCTAssertNil(PartnerClock.text(at: evening, there: TimeZone(identifier: "Asia/Tokyo")!, here: seoul, locale: english))
    }

    func testNearbyPointsShareOneLookup() {
        XCTAssertEqual(TimeZoneLookup.cell(.init(latitude: 48.85, longitude: 2.35)),
                       TimeZoneLookup.cell(.init(latitude: 48.90, longitude: 2.40)))
        XCTAssertNotEqual(TimeZoneLookup.cell(.init(latitude: 48.85, longitude: 2.35)),
                          TimeZoneLookup.cell(.init(latitude: 37.55, longitude: 126.98)))
    }
}
