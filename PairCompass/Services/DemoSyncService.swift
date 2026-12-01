import CoreLocation
import Foundation

/// How an imaginary group member behaves while demo mode is on.
/// Each case is a closed-form function of elapsed time, so nothing has to be
/// simulated on a timer — the position is derived whenever it is fetched.
enum DemoScenario: String, CaseIterable, Identifiable, Sendable {
    case orbit
    case approaching
    case receding
    case stationary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .orbit: return "주변을 돌기"
        case .approaching: return "다가오기"
        case .receding: return "멀어지기"
        case .stationary: return "가만히 서 있기"
        }
    }

    var detail: String {
        switch self {
        case .orbit:
            return "80~420m 사이를 오가며 2분에 한 바퀴 돕니다. 바늘과 거리가 모두 움직입니다."
        case .approaching:
            return "800m 밖에서 코앞까지 2분에 걸쳐 다가옵니다. 5m 안으로 들어오면 근거리 모드로 넘어갑니다."
        case .receding:
            return "바로 옆에서 출발해 800m까지 멀어졌다가 다시 반복합니다."
        case .stationary:
            return "북동쪽 180m 지점에 계속 서 있습니다. 기기를 돌려 바늘만 확인할 때 좋습니다."
        }
    }

    var symbolName: String {
        switch self {
        case .orbit: return "arrow.clockwise.circle"
        case .approaching: return "arrow.down.right.and.arrow.up.left"
        case .receding: return "arrow.up.left.and.arrow.down.right"
        case .stationary: return "figure.stand"
        }
    }
}

/// In-memory transport for the simulator / first run.
/// Seats I did not publish myself are filled with imaginary members moving
/// according to their scenario, so the whole group compass can be verified
/// without three more phones and without CloudKit being configured yet.
@MainActor
final class DemoSyncService: BeaconSyncService {

    /// The code the one-tap demo joins. Only uses `PairingCode.alphabet`.
    static let groupCode = "TESTMATE"

    private static let names = ["지훈", "서연", "민재"]

    /// Floors above me, per imaginary member. The one that walks up to you is
    /// deliberately two floors up: that is the department-store case the floor
    /// readout exists for.
    private static let floorOffsets = [2, -1, 0]

    /// Supplies "where am I right now" so the imaginary members stay nearby.
    var anchorProvider: (() -> CLLocationCoordinate2D?)?

    /// The scenario driving the *first* imaginary member. The others get fixed
    /// complementary behaviours so the screen shows more than one kind of motion.
    var scenario: DemoScenario = .orbit {
        didSet {
            guard scenario != oldValue else { return }
            // Restart the trajectory so a freshly picked scenario starts at its beginning.
            scenarioStartedAt = Date()
        }
    }

    /// How many people the demo group has in total, me included (2...4).
    var memberCount: Int = 2 {
        didSet { memberCount = min(max(memberCount, 2), GroupSlot.capacity) }
    }

    /// My own seat, left empty until I publish rather than filled with a stranger.
    var reservedSlot: Int = 1

    private var storage: [String: BeaconSnapshot] = [:]
    private var scenarioStartedAt = Date()

    private let loopDuration: TimeInterval = 120
    private let farDistance: CLLocationDistance = 800
    private let nearDistance: CLLocationDistance = 3

    func publish(_ snapshot: BeaconSnapshot) async throws {
        storage[key(snapshot.groupCode, snapshot.slot)] = snapshot
    }

    func fetchGroup(code: String) async throws -> [BeaconSnapshot] {
        var result: [BeaconSnapshot] = []
        var imaginaryIndex = 0

        for slot in GroupSlot.all {
            if let mine = storage[key(code, slot)] {
                result.append(mine)
                continue
            }
            // My own seat stays empty until I publish into it.
            guard slot != reservedSlot else { continue }
            // Fill the rest up to the requested group size (which counts me).
            guard imaginaryIndex < min(memberCount - 1, Self.names.count) else { continue }
            guard let anchor = anchorProvider?() else { continue }
            result.append(imaginaryMember(code: code,
                                          slot: slot,
                                          index: imaginaryIndex,
                                          around: anchor))
            imaginaryIndex += 1
        }
        return result.sorted { $0.slot < $1.slot }
    }

    func withdraw(groupCode: String, slot: Int) async throws {
        storage[key(groupCode, slot)] = nil
    }

    // MARK: - Pokes

    /// There is nobody on the other end, so the demo pokes *back*: a local
    /// notification a couple of seconds later, as if an imaginary member had
    /// answered. Enough to see the banner, the sound and the tap-through
    /// without CloudKit, a paid account or a second phone.
    func sendPoke(_ poke: Poke) async throws {
        let name = Self.names.first ?? "지훈"
        // Deliberately not `try?`: if the notification cannot be shown, the
        // caller has to know, or the button reports a send that never happened.
        try await PushService.scheduleLocalPoke(fromName: name,
                                                fromSlot: poke.toSlot,
                                                groupCode: poke.groupCode,
                                                after: 3)
    }

    /// Demo mode never reaches the network, so there is nothing to subscribe to.
    func subscribeToPokes(groupCode: String, slot: Int) async throws {}

    func unsubscribeFromPokes() async throws {}

    // MARK: - The imaginary members

    private func key(_ code: String, _ slot: Int) -> String {
        "\(code.uppercased())-\(slot)"
    }

    private func imaginaryMember(code: String,
                                 slot: Int,
                                 index: Int,
                                 around anchor: CLLocationCoordinate2D) -> BeaconSnapshot {
        let elapsed = Date().timeIntervalSince(scenarioStartedAt)
        let position = trajectory(at: elapsed, index: index)

        return BeaconSnapshot(
            groupCode: code.uppercased(),
            slot: slot,
            memberID: "demo-\(index)",
            displayName: Self.names[index],
            coordinate: Geo.coordinate(from: anchor,
                                       bearing: position.bearing,
                                       distance: position.distance),
            horizontalAccuracy: 8,
            // Always fresh — otherwise the demo would report itself as stale.
            updatedAt: Date(),
            pressureKPa: Barometry.pressure(
                at: Double(Self.floorOffsets[index]) * HeightRelation.assumedFloorHeight
            )
        )
    }

    /// Where a member sits relative to me, `seconds` into the scenario.
    private func trajectory(at seconds: TimeInterval,
                            index: Int) -> (bearing: Double, distance: CLLocationDistance) {
        // Members after the first get their own motion so the dial is never
        // three arrows doing the same thing.
        let effective: DemoScenario = index == 0 ? scenario : (index == 1 ? .orbit : .stationary)
        let phaseShift = Double(index) * 137          // degrees, keeps them apart
        let progress = seconds.truncatingRemainder(dividingBy: loopDuration) / loopDuration
        let span = farDistance - nearDistance

        switch effective {
        case .orbit:
            // One full lap per loop, with the radius breathing on a shorter cycle
            // so the distance readout is never frozen.
            let bearing = Geo.normalized(progress * 360 + phaseShift)
            let radius = index == 0 ? 250.0 : 140.0
            let distance = radius + (radius * 0.68) * sin(seconds / 47 * 2 * .pi + Double(index))
            return (bearing, distance)

        case .approaching:
            // Closes in over the first 70% of the loop, then mills around within
            // a few metres — otherwise the close-range screen would flash past
            // in two seconds and could never be looked at.
            let bearing = Geo.normalized(35 + seconds / 6 + phaseShift)
            if progress < 0.7 {
                return (bearing, farDistance - span * (progress / 0.7))
            }
            let wander = 2.4 + 1.6 * sin(seconds / 5 * 2 * .pi)
            return (bearing, wander)

        case .receding:
            return (Geo.normalized(215 - seconds / 6 + phaseShift), nearDistance + span * progress)

        case .stationary:
            return (Geo.normalized(45 + phaseShift), index == 0 ? 180 : 320)
        }
    }
}
