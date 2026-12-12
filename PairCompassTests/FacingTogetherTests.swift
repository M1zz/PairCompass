import XCTest
@testable import PairCompass

/// The core moment, end to end through the app model: turn to someone who is
/// turned to me, it becomes mutual, a signal goes out and theirs comes back.
/// Runs on the demo partner, so it needs no network and no second phone.
@MainActor
final class FacingTogetherTests: XCTestCase {

    private var model: AppModel!
    private var savedDefaults: [String: Any] = [:]

    override func setUp() async throws {
        savedDefaults = UserDefaults.standard.dictionaryRepresentation()
        model = AppModel()
        model.headingIsScripted = true          // the test turns the dial, not the phone's compass
        model.startDemo()
        model.demo.forcedFacing = true          // the partner looks my way
        await model.refreshNow()
    }

    override func tearDown() async throws {
        await model.leaveGroup()                 // ends the demo
        model = nil
        // Put the host app's settings back the way they were.
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where savedDefaults[key] == nil {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in savedDefaults { defaults.set(value, forKey: key) }
    }

    private func turn(to heading: Double) {
        model.rotateSimulatedHeading(by: heading - (model.effectiveHeading ?? 0))
    }

    private var partner: AppModel.Member? { model.focusedMember }

    func testTurningTowardsEachOtherIsMutual() throws {
        let partner = try XCTUnwrap(partner)
        let angle = try XCTUnwrap(partner.needleAngle)
        // Facing away: they look at me, I do not look at them.
        turn(to: (model.effectiveHeading ?? 0) + angle + 180)
        XCTAssertFalse(model.isMutual)
        // Turn to where their arrow points.
        let toward = try XCTUnwrap(self.partner?.needleAngle)
        turn(to: (model.effectiveHeading ?? 0) + toward)
        XCTAssertEqual(model.facingMemberID, partner.memberID)
        XCTAssertTrue(model.isMutual)
        XCTAssertNotNil(model.mutualSince)
    }

    func testSignalGoesOutAndComesBack() async throws {
        let toward = try XCTUnwrap(partner?.needleAngle)
        turn(to: (model.effectiveHeading ?? 0) + toward)
        XCTAssertTrue(model.isMutual)

        let member = try XCTUnwrap(partner)
        XCTAssertNil(model.incomingSignal)
        await model.sendSignal(to: member)
        // The demo partner answers a moment later; the next look at the group picks it up.
        try await Task.sleep(for: .seconds(1.8))
        await model.refreshNow()
        let signal = try XCTUnwrap(model.incomingSignal, "their signal never arrived")
        XCTAssertEqual(signal.slot, member.slot)

        XCTAssertEqual(signal.count, 1)

        // Seen once is enough: looking again does not replay it.
        model.incomingSignal = nil
        await model.refreshNow()
        XCTAssertNil(model.incomingSignal)
    }

    func testRapidTapsComeBackAsABurst() async throws {
        let toward = try XCTUnwrap(partner?.needleAngle)
        turn(to: (model.effectiveHeading ?? 0) + toward)
        let member = try XCTUnwrap(partner)
        for _ in 0..<4 { await model.sendSignal(to: member) }
        try await Task.sleep(for: .seconds(1.8))
        await model.refreshNow()
        let signal = try XCTUnwrap(model.incomingSignal, "their burst never arrived")
        XCTAssertEqual(signal.count, 4)
    }
}
