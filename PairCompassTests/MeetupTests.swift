import CloudKit
import XCTest
@testable import PairCompass

/// 만나기 약속: 내일부터 만들 수 있고, 상대가 좋다고 해야 체결된다. 체결된 약속만 울린다.
@MainActor
final class MeetupTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_798_200_000)
    private var seoul: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return c
    }

    private func meetup(at date: Date, state: Meetup.State = .pending) -> Meetup {
        Meetup(groupCode: "ABCDEFGH", from: .init(memberID: "me", name: "민준", slot: 1),
               to: .init(memberID: "you", name: "지수", slot: 2),
               meetAt: date, state: state, changedBy: "me", changedAt: now)
    }

    func testStartsTomorrow() {
        let first = Meetup.earliest(after: now, calendar: seoul)
        XCTAssertFalse(seoul.isDate(first, inSameDayAs: now))
        XCTAssertEqual(seoul.dateComponents([.day], from: seoul.startOfDay(for: now), to: first).day, 1)
        XCTAssertGreaterThanOrEqual(Meetup.suggested(after: now, calendar: seoul), first)
    }

    func testOnlyTheOneAskedCanAgree() throws {
        let asked = meetup(at: now.addingTimeInterval(86_400))
        XCTAssertNil(asked.accepted(by: "me", at: now), "보낸 사람이 스스로 체결할 수 없다")
        XCTAssertNil(asked.accepted(by: "stranger", at: now))
        XCTAssertEqual(try XCTUnwrap(asked.accepted(by: "you", at: now)).state, .agreed)
    }

    func testUnansweredOneEndsAtItsTime() {
        let asked = meetup(at: now.addingTimeInterval(60))
        XCTAssertTrue(asked.isLive(at: now))
        XCTAssertFalse(asked.isLive(at: now.addingTimeInterval(61)))
        XCTAssertNil(asked.accepted(by: "you", at: now.addingTimeInterval(61)))
    }

    func testOnlyAgreedOnesRing() {
        let date = Date().addingTimeInterval(86_400)
        XCTAssertTrue(MeetupAlarm.rings(for: [meetup(at: date)], me: "me").isEmpty)
        XCTAssertTrue(MeetupAlarm.rings(for: [meetup(at: date, state: .off)], me: "me").isEmpty)
        let rings = MeetupAlarm.rings(for: [meetup(at: date, state: .agreed)], me: "me")
        XCTAssertEqual(rings.map(\.at), [date.addingTimeInterval(-600), date])
        XCTAssertTrue(rings.allSatisfy { $0.title.contains("지수") }, "상대 이름으로 울려야 한다")
        XCTAssertTrue(MeetupAlarm.rings(for: [meetup(at: date, state: .agreed)], me: "you")
            .allSatisfy { $0.title.contains("민준") })
    }

    func testRemindingRests() {
        let asked = meetup(at: now.addingTimeInterval(86_400))
        XCTAssertNil(asked.reminded(by: "me", at: now.addingTimeInterval(30)))
        XCTAssertNil(asked.reminded(by: "you", at: now.addingTimeInterval(120)))
        XCTAssertNotNil(asked.reminded(by: "me", at: now.addingTimeInterval(120)))
    }

    /// 두 폰이 자리와 상관없이 같은 기록을 찾고, 알림은 바꾼 사람이 아니라 상대에게 간다.
    func testRecordGoesToTheOtherSide() throws {
        XCTAssertEqual(Meetup.recordName(groupCode: "abcdefgh", "me", "you"),
                       Meetup.recordName(groupCode: "ABCDEFGH", "you", "me"))
        let asked = meetup(at: now.addingTimeInterval(86_400))
        let record = CKRecord(recordType: Meetup.recordType, recordID: .init(recordName: asked.id))
        asked.apply(to: record)
        XCTAssertEqual(record["notifySlot"] as? Int, 2)
        XCTAssertEqual(record["changedByName"] as? String, "민준")
        XCTAssertEqual(Meetup(record: record), asked)
        try XCTUnwrap(asked.accepted(by: "you", at: now)).apply(to: record)
        XCTAssertEqual(record["notifySlot"] as? Int, 1)
        XCTAssertEqual(record["changedByName"] as? String, "지수")
        XCTAssertNil(record["latitude"], "약속에는 위치가 들어가지 않는다")
    }

    // MARK: 두 폰

    /// 두 사람이 함께 읽고 쓰는 서버.
    private final class Server: BeaconSyncService {
        var meetups: [String: Meetup] = [:]
        func publish(_ snapshot: BeaconSnapshot) async throws {}
        func fetchGroupState(code: String) async throws -> GroupState { GroupState(beacons: [], claims: []) }
        func withdraw(groupCode: String, slot: Int, memberID: String) async throws {}
        func sendPoke(_ poke: Poke) async throws {}
        func syncPokeSubscriptions(_ seats: [Seat]) async throws {}
        var recordsAppBuild: Bool { false }
        func accountName() async -> String? { nil }
        func fetchMeetups(ids: [String]) async throws -> [Meetup] { ids.compactMap { meetups[$0] } }
        func saveMeetup(_ meetup: Meetup) async throws { meetups[meetup.id] = meetup }
    }

    private func phone(_ server: Server, me: (memberID: String, name: String), slot: Int,
                       partner: Meetup.Person) throws -> MeetupBook {
        let suite = "MeetupTests.\(me.memberID)"
        UserDefaults().removePersistentDomain(forName: suite)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return MeetupBook(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)),
                          service: { server },
                          pairs: { [.init(groupCode: "ABCDEFGH", mySlot: slot, partner: partner)] },
                          me: { me }, isDemo: { false })
    }

    func testPromiseAcrossTwoPhones() async throws {
        let server = Server()
        let mine = try phone(server, me: ("me", "민준"), slot: 1, partner: .init(memberID: "you", name: "지수", slot: 2))
        let yours = try phone(server, me: ("you", "지수"), slot: 2, partner: .init(memberID: "me", name: "민준", slot: 1))
        let pair = mine.pair(for: meetup(at: Meetup.suggested()))

        let today = await mine.propose(to: pair, at: Date().addingTimeInterval(60))
        XCTAssertFalse(today, "오늘은 고를 수 없다")
        let sent = await mine.propose(to: pair, at: Meetup.suggested())
        XCTAssertTrue(sent)
        XCTAssertEqual(mine.live().first?.state, .pending, "상대가 답하기 전에는 미체결")
        let twice = await mine.propose(to: pair, at: Meetup.suggested())
        XCTAssertFalse(twice, "한 사람과는 한 번에 하나")

        await yours.refresh()
        let asked = try XCTUnwrap(yours.asked())
        await yours.accept(asked)
        await mine.refresh()
        XCTAssertEqual(mine.live().first?.state, .agreed, "좋아요를 누르면 두 폰 모두 체결")

        await mine.callOff(try XCTUnwrap(mine.live().first))
        await yours.refresh()
        XCTAssertTrue(yours.live().isEmpty, "취소하면 상대 폰에서도 사라진다")
    }

    func testWaitingFigureComesNearerAsITurn() {
        XCTAssertEqual(Meetup.approach(offAxis: 180), 0)
        XCTAssertEqual(Meetup.approach(offAxis: 0), 1)
        XCTAssertLessThan(Meetup.approach(offAxis: 120), Meetup.approach(offAxis: 60))
        // The last of the turn covers the most ground.
        XCTAssertLessThan(Meetup.approach(offAxis: 90), 0.5)
        XCTAssertEqual(Meetup.approach(offAxis: 400), 0)
    }
}
