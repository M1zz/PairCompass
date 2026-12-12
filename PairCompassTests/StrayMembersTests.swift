import XCTest
@testable import PairCompass

/// A look at one group that landed after a switch to another used to write the
/// first group's people into the second. The lists are put right once.
@MainActor
final class StrayMembersTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "StrayMembersTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func save(_ code: String, _ members: [(String, Int)]) {
        let known = members.map { AppModel.KnownMember(memberID: $0.0, slot: $0.1, name: $0.0) }
        defaults.set(try? JSONEncoder().encode(known), forKey: "knownMembers.\(code)")
    }

    private func saved(_ code: String) -> [String] {
        let data = defaults.data(forKey: "knownMembers.\(code)") ?? Data()
        return ((try? JSONDecoder().decode([AppModel.KnownMember].self, from: data)) ?? []).map(\.memberID)
    }

    func testSomeoneOnTwoListsLeavesBoth() {
        save("AAAAAAAA", [("jisyung", 2), ("jen", 3)])
        save("BBBBBBBB", [("jen", 2), ("river", 3), ("leeo", 4)])
        var groups = [AppModel.Membership(code: "AAAAAAAA", slot: 1, names: ["jisyung", "jen"]),
                      AppModel.Membership(code: "BBBBBBBB", slot: 1, names: ["jen", "river", "leeo"])]

        AppModel.settleStrayKnownMembers(&groups, defaults)

        XCTAssertEqual(saved("AAAAAAAA"), ["jisyung"])
        XCTAssertEqual(saved("BBBBBBBB"), ["river", "leeo"])
        XCTAssertEqual(groups[0].names, ["jisyung"])
        XCTAssertEqual(groups[1].names, ["river", "leeo"])
    }

    func testRunsOnlyOnce() {
        var groups = [AppModel.Membership(code: "AAAAAAAA", slot: 1),
                      AppModel.Membership(code: "BBBBBBBB", slot: 1)]
        AppModel.settleStrayKnownMembers(&groups, defaults)

        // Someone who really is in both groups, met after the clean-up, stays.
        save("AAAAAAAA", [("jen", 2)])
        save("BBBBBBBB", [("jen", 2)])
        AppModel.settleStrayKnownMembers(&groups, defaults)

        XCTAssertEqual(saved("AAAAAAAA"), ["jen"])
        XCTAssertEqual(saved("BBBBBBBB"), ["jen"])
    }

    func testOneGroupIsLeftAlone() {
        save("AAAAAAAA", [("jisyung", 2)])
        var groups = [AppModel.Membership(code: "AAAAAAAA", slot: 1, names: ["jisyung"])]
        AppModel.settleStrayKnownMembers(&groups, defaults)
        XCTAssertEqual(saved("AAAAAAAA"), ["jisyung"])
        XCTAssertEqual(groups[0].names, ["jisyung"])
    }
}
