import XCTest
@testable import PairCompass

/// 받은 코드로 들어가기: 아무도 없는 코드는 새 그룹이 되지 않고 이유를 말한다.
@MainActor
final class JoinGroupTests: XCTestCase {

    /// 서버 대신 자리만 돌려준다.
    private final class FakeServer: BeaconSyncService {
        var seats: [String: [BeaconSnapshot]] = [:]
        var recordsAppBuild: Bool { false }

        func publish(_ snapshot: BeaconSnapshot) async throws {
            seats[snapshot.groupCode, default: []].removeAll { $0.slot == snapshot.slot }
            seats[snapshot.groupCode, default: []].append(snapshot)
        }
        func fetchGroupState(code: String) async throws -> GroupState {
            let here = seats[code] ?? []
            return GroupState(beacons: here.filter(\.hasLocation), claims: here.map {
                SeatClaim(slot: $0.slot, memberID: $0.memberID, displayName: $0.displayName,
                          updatedAt: $0.updatedAt, hasLocation: $0.hasLocation)
            })
        }
        func withdraw(groupCode: String, slot: Int, memberID: String) async throws {
            seats[groupCode]?.removeAll { $0.slot == slot && $0.memberID == memberID }
        }
        func sendPoke(_ poke: Poke) async throws {}
        func syncPokeSubscriptions(_ seats: [Seat]) async throws {}
        func accountName() async -> String? { nil }
    }

    private var model: AppModel!
    private var server: FakeServer!
    private let suite = "JoinGroupTests"

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        server = FakeServer()
        model = AppModel(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        model.cloudKit = server
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    func testUnknownCodeDoesNotFoundAGroup() async {
        await model.joinGroup(code: "ZZZZ-9Q9Q")
        XCTAssertFalse(model.isInGroup)
        XCTAssertTrue(model.memberships.isEmpty)
        guard case .failed = model.syncStatus else { return XCTFail("왜 못 들어가는지 말하지 않는다") }
    }

    /// 위치가 아직 없는 사람이 만든 그룹의 코드도 바로 쓸 수 있다.
    func testSeatGoesUpAsSoonAsAGroupIsMade() async throws {
        let model = model!, server = server!
        start { await model.createGroup() }
        try await until { !server.seats.isEmpty }
        XCTAssertEqual(server.seats[model.groupCode]?.map(\.slot), [1])
        XCTAssertEqual(server.seats[model.groupCode]?.first?.hasLocation, false)
    }

    func testReceivedCodeJoinsTheSameGroup() async throws {
        let model = model!, server = server!
        server.seats["ABCDEFGH"] = [.seatHold(groupCode: "ABCDEFGH", slot: 1, memberID: "friend", displayName: "민지", kicks: [])]
        start { await model.joinGroup(code: "abcd-efgh") }
        try await until { model.isInGroup }
        XCTAssertEqual(model.groupCode, "ABCDEFGH")
        XCTAssertEqual(model.mySlot, 2)
    }

    /// 들어간 뒤에는 알림 허락 창이 떠서 답을 기다린다. 시험은 끝까지 기다리지 않는다.
    private func start(_ work: @escaping @MainActor () async -> Void) {
        Task { @MainActor in await work() }
    }

    private func until(_ done: @MainActor () -> Bool) async throws {
        for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(done(), "5초 안에 끝나지 않았다")
    }
}
