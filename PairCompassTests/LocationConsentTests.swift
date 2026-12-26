import CloudKit
import CoreLocation
import XCTest
@testable import PairCompass

/// 동의 전에는 위치가 나가지 않고, 제공한 기록은 남고, 오래된 위치는 보이지 않는다.
@MainActor
final class LocationConsentTests: XCTestCase {

    private let suite = "LocationConsentTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func existingUser() throws -> AppModel {
        let group = AppModel.Membership(code: "ABCDEFGH", slot: 1)
        defaults.set(try JSONEncoder().encode([group]), forKey: "memberships")
        defaults.set("ABCDEFGH", forKey: "groupCode")
        defaults.set(1, forKey: "mySlot")
        let model = AppModel(defaults: defaults)
        model.cloudKit = DemoSyncService()
        return model
    }

    func testExistingPeopleAreAskedAndNothingLeavesBefore() throws {
        let model = try existingUser()
        XCTAssertTrue(model.asksConsent)
        XCTAssertFalse(model.maySendLocation)
    }

    func testNotNowKeepsSharingOffUntilAgreed() throws {
        let model = try existingUser()
        model.postponeLocationTerms()
        XCTAssertFalse(model.isSharing)
        model.setSharing(true)
        XCTAssertFalse(model.maySendLocation, "동의 없이 켜지면 안 된다")
        XCTAssertTrue(model.asksConsent)
    }

    func testAgreeingIsRememberedAndWithdrawingClears() async throws {
        let model = try existingUser()
        model.ledger.agree()
        model.ledger.note(groupCode: "ABCDEFGH", to: [.init(memberID: "you", name: "지수")])
        XCTAssertTrue(AppModel(defaults: defaults).ledger.hasConsent)
        await model.withdrawLocationConsent()
        XCTAssertFalse(model.maySendLocation)
        let again = AppModel(defaults: defaults)
        XCTAssertFalse(again.ledger.hasConsent)
        XCTAssertTrue(again.ledger.log.entries.isEmpty)
    }

    /// 위치정보법이 약관에 적으라고 한 사업자 정보.
    func testTermsNameTheOperator() throws {
        let first = try XCTUnwrap(LocationTermsScreen.articles.first).body
        for fact in [OperatorInfo.name, OperatorInfo.address, OperatorInfo.phone, OperatorInfo.email] {
            XCTAssertFalse(fact.isEmpty)
            XCTAssertTrue(first.contains(fact))
        }
    }

    func testRecordIsOnePerGroupPerDay() {
        var log = ProvisionLog()
        let day = Date(timeIntervalSince1970: 1_798_200_000)
        let jisu = ProvisionEntry.Recipient(memberID: "you", name: "지수")
        let mom = ProvisionEntry.Recipient(memberID: "mom", name: "엄마")
        XCTAssertTrue(log.note(groupCode: "A", to: [jisu], at: day))
        XCTAssertFalse(log.note(groupCode: "A", to: [jisu], at: day.addingTimeInterval(5)))
        XCTAssertTrue(log.note(groupCode: "A", to: [jisu, mom], at: day.addingTimeInterval(9)))
        XCTAssertEqual(log.entries.count, 1)
        XCTAssertEqual(log.entries[0].count, 3)
        XCTAssertEqual(log.recipients(since: day), ["지수", "엄마"])

        log.markSaved(log.entries[0])
        XCTAssertTrue(log.unsaved(at: day.addingTimeInterval(10)).isEmpty)
        log.note(groupCode: "A", to: [jisu], at: day.addingTimeInterval(20))
        XCTAssertTrue(log.unsaved(at: day.addingTimeInterval(21)).isEmpty, "오늘 것은 매번 올리지 않는다")
        XCTAssertEqual(log.unsaved(at: day.addingTimeInterval(86_400)).count, 1, "하루가 끝나면 마저 올린다")
        XCTAssertTrue(log.expired(at: day.addingTimeInterval(180 * 86_400)).isEmpty)
        XCTAssertEqual(log.expired(at: day.addingTimeInterval(190 * 86_400)).count, 1)
    }

    func testNoticeComesAfterThirtyDays() {
        let ledger = LocationLedger(defaults: defaults, isBypassed: false)
        let start = Date(timeIntervalSince1970: 1_798_200_000)
        ledger.agree(at: start)
        let later = start.addingTimeInterval(31 * 86_400)
        XCTAssertFalse(ledger.isNoticeDue(at: later), "아무에게도 제공하지 않았으면 알릴 것이 없다")
        ledger.note(groupCode: "A", to: [.init(memberID: "you", name: "지수")], at: start.addingTimeInterval(60))
        XCTAssertFalse(ledger.isNoticeDue(at: start.addingTimeInterval(29 * 86_400)))
        XCTAssertTrue(ledger.isNoticeDue(at: later))
        ledger.markNoticed(at: later)
        XCTAssertFalse(ledger.isNoticeDue(at: later.addingTimeInterval(60)))
    }

    func testPositionOlderThanAWeekIsNotShown() {
        func record(daysAgo: Double) -> CKRecord {
            let snapshot = BeaconSnapshot(groupCode: "A", slot: 1, memberID: "you", displayName: "지수",
                                          coordinate: .init(latitude: 37, longitude: 127),
                                          updatedAt: Date().addingTimeInterval(-daysAgo * 86_400))
            let record = CKRecord(recordType: BeaconSnapshot.recordType)
            snapshot.apply(to: record)
            return record
        }
        XCTAssertNotNil(BeaconSnapshot(record: record(daysAgo: 6)))
        XCTAssertNil(BeaconSnapshot(record: record(daysAgo: 8)))
    }
}
