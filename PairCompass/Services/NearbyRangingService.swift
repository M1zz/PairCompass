import Foundation
import NearbyInteraction
import Observation
import simd

/// A close-range fix on one member: centimetre-scale distance and, when the
/// phone can measure it, the direction relative to the top of the screen.
struct NearbyReading: Equatable {
    enum Source: Equatable {
        case ultraWideband
        case simulated
    }

    var distance: Double            // metres
    /// Degrees clockwise from "straight ahead". Nil when the peer is out of the
    /// direction-finding cone, which happens often — distance still works.
    var azimuth: Double?
    var source: Source
    var updatedAt: Date

    var isFresh: Bool {
        Date().timeIntervalSince(updatedAt) < 5
    }
}

/// UWB ranging between group members, one `NISession` per peer seat.
///
/// GPS is useless for the last few metres — a ±10 m fix means the bearing to
/// someone 15 m away can be 40° wrong. The U1/U2 chip measures the peer
/// directly instead, so this takes over once you are close.
///
/// Discovery tokens are exchanged through the beacon records: each device
/// publishes one token *per peer seat* (a session's token only identifies that
/// session), and picks up the token the peer published for its own seat.
@Observable
final class NearbyRangingService: NSObject, NISessionDelegate {

    /// How a session is configured. The two modes are mutually exclusive on the
    /// radio, so the app has to pick one per peer and both phones must pick the
    /// same one — see `RangingMode` for how that is arranged without a
    /// negotiation round trip.
    enum RangingMode: Equatable {
        /// Standard NearbyInteraction: distance *and* direction, ~9 m on U1.
        /// This is what the close-range arrow needs.
        case precise
        /// Extended distance measurement (U2, iPhone 15 Pro and later): reaches
        /// far past the standard range but reports **distance only** — no
        /// direction vector ever arrives. Useful while still far apart, fatal
        /// if left on for the last few metres.
        case extended

        /// Turn on extended range only well outside the distance at which the
        /// arrow matters, and turn it off again a good deal earlier, so the two
        /// phones never sit right on the boundary disagreeing with each other.
        static let enterExtendedAbove: Double = 60
        static let leaveExtendedBelow: Double = 40
    }

    /// What one peer link is doing right now. Exists so the 그룹 탭 can say why
    /// there is no arrow instead of leaving it to be guessed on a field test.
    enum LinkState: Equatable {
        case idle
        /// A session (and a token) exists, but the peer has not published a
        /// token addressed to us yet — the CloudKit round trip takes a moment.
        case waitingForToken
        /// Configured and running; no measurement has landed yet.
        case connecting
        /// Measuring. `hasDirection` is false while only distance arrives,
        /// which is normal out of the cone and permanent in extended mode.
        case ranging(hasDirection: Bool)
        case lost(String)

        var isRanging: Bool {
            if case .ranging = self { return true }
            return false
        }
    }

    /// Everything the diagnostics panel shows about one peer link.
    struct LinkDiagnostics: Equatable {
        var state: LinkState = .idle
        var mode: RangingMode = .precise
        /// True once a direction vector has arrived at least once on this link.
        /// A link that ranges for a minute without this is the tell-tale sign
        /// of extended mode, or of a peer that never comes into the cone.
        var everSawDirection = false
        var lastDirectionAt: Date?
        var lastDistanceAt: Date?
        /// When we last picked up a token the peer published for our seat.
        var tokenReceivedAt: Date?
        var lastError: String?
    }

    /// Live readings keyed by the peer's seat number.
    private(set) var readings: [Int: NearbyReading] = [:]

    /// The tokens to publish, keyed by the peer seat each one is meant for.
    private(set) var tokensToPublish: [Int: Data] = [:]

    /// One entry per peer seat we are trying to range with.
    private(set) var diagnostics: [Int: LinkDiagnostics] = [:]

    /// False on the Simulator and on hardware without a U1/U2 chip.
    let isSupported: Bool = NISession.deviceCapabilities.supportsPreciseDistanceMeasurement

    /// Direction is a separate capability from distance, and the arrow depends
    /// on it entirely — worth reporting on its own.
    let supportsDirection: Bool = NISession.deviceCapabilities.supportsDirectionMeasurement

    /// U2 hardware (iPhone 15 Pro and later) can range far past the ~10 m the
    /// U1 manages. It buys distance at the cost of direction, so it is only
    /// used while the peer is too far away for the arrow to matter.
    let supportsExtendedDistance: Bool = NISession.deviceCapabilities.supportsExtendedDistanceMeasurement

    private var sessions: [Int: NISession] = [:]
    /// Peer seats we have already started ranging with, so tokens are not re-run.
    private var connectedTokens: [Int: Data] = [:]
    /// The mode each live session was actually configured with.
    private var activeModes: [Int: RangingMode] = [:]
    /// Seats whose peer could not cope with extended range, so the retry runs
    /// in plain mode instead of looping on the same failure.
    private var extendedDistanceRefused: Set<Int> = []

    // MARK: - Lifecycle

    /// Makes sure a session (and therefore a publishable token) exists for `slot`.
    func prepare(peerSlots: [Int]) {
        guard isSupported else { return }
        for slot in peerSlots where sessions[slot] == nil {
            let session = NISession()
            session.delegate = self
            session.delegateQueue = .main
            sessions[slot] = session
            if let token = session.discoveryToken,
               let data = try? NSKeyedArchiver.archivedData(withRootObject: token,
                                                            requiringSecureCoding: true) {
                tokensToPublish[slot] = data
            }
            if diagnostics[slot] == nil || diagnostics[slot]?.state == .idle {
                diagnostics[slot, default: LinkDiagnostics()].state = .waitingForToken
            }
        }
        // Drop sessions for seats that left the group.
        for (slot, session) in sessions where !peerSlots.contains(slot) {
            session.invalidate()
            sessions[slot] = nil
            tokensToPublish[slot] = nil
            connectedTokens[slot] = nil
            activeModes[slot] = nil
            readings[slot] = nil
            diagnostics[slot] = nil
        }
    }

    /// Starts (or reconfigures) ranging with the peer sitting in `slot`.
    ///
    /// Called on every fetch, so it has to be cheap and idempotent: it only
    /// touches the radio when the token or the mode actually changed.
    func connect(peerSlot slot: Int, tokenData: Data, mode requested: RangingMode) {
        guard isSupported, let session = sessions[slot] else { return }

        let isNewToken = connectedTokens[slot] != tokenData
        // A peer that could not do extended range keeps its plain-mode verdict
        // until it comes back with a brand new token (a brand new session).
        if isNewToken { extendedDistanceRefused.remove(slot) }

        var mode = requested
        if mode == .extended && (!supportsExtendedDistance || extendedDistanceRefused.contains(slot)) {
            mode = .precise
        }

        guard isNewToken || activeModes[slot] != mode else { return }
        guard let token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NIDiscoveryToken.self,
                                                                  from: tokenData) else { return }

        connectedTokens[slot] = tokenData
        activeModes[slot] = mode
        diagnostics[slot, default: LinkDiagnostics()].tokenReceivedAt = Date()
        diagnostics[slot, default: LinkDiagnostics()].mode = mode
        diagnostics[slot, default: LinkDiagnostics()].state = .connecting
        // A reconfigure starts a fresh measurement; the old direction verdict
        // belongs to the old mode and would otherwise be read as current.
        diagnostics[slot, default: LinkDiagnostics()].everSawDirection = false

        let configuration = NINearbyPeerConfiguration(peerToken: token)
        // Both ends have to agree. They do so without talking to each other:
        // the mode is a function of the map distance between the two beacons,
        // which both phones compute from the same pair of coordinates. If they
        // do disagree the session invalidates and `didInvalidateWith` retries
        // this seat in plain mode — the safe direction to fail in.
        if mode == .extended {
            configuration.isExtendedDistanceMeasurementEnabled = true
        }
        session.run(configuration)
    }

    func stopAll() {
        for session in sessions.values { session.invalidate() }
        sessions.removeAll()
        tokensToPublish.removeAll()
        connectedTokens.removeAll()
        activeModes.removeAll()
        readings.removeAll()
        diagnostics.removeAll()
        extendedDistanceRefused.removeAll()
    }

    /// Feeds the demo a reading so the close-range screen can be experienced
    /// without two UWB phones in the same room.
    func setSimulatedReading(_ reading: NearbyReading?, forPeerSlot slot: Int) {
        readings[slot] = reading
    }

    /// The mode to ask for at this map distance, given what is running now.
    ///
    /// The two thresholds are far apart so that GPS noise cannot make one phone
    /// say "extended" while the other says "precise" — by 60 m the error in the
    /// gap is small next to the gap itself.
    func preferredMode(forPeerSlot slot: Int, mapDistance: Double?) -> RangingMode {
        guard supportsExtendedDistance, let mapDistance else { return .precise }
        switch activeModes[slot] {
        case .extended:
            return mapDistance < RangingMode.leaveExtendedBelow ? .precise : .extended
        default:
            return mapDistance > RangingMode.enterExtendedAbove ? .extended : .precise
        }
    }

    // MARK: - NISessionDelegate

    func session(_ session: NISession, didUpdate nearbyObjects: [NINearbyObject]) {
        guard let slot = slot(of: session), let object = nearbyObjects.first else { return }
        guard let distance = object.distance else { return }

        let azimuth = Self.azimuth(of: object.direction)
        readings[slot] = NearbyReading(distance: Double(distance),
                                       azimuth: azimuth,
                                       source: .ultraWideband,
                                       updatedAt: Date())

        diagnostics[slot, default: LinkDiagnostics()].lastDistanceAt = Date()
        diagnostics[slot, default: LinkDiagnostics()].state = .ranging(hasDirection: azimuth != nil)
        diagnostics[slot, default: LinkDiagnostics()].lastError = nil
        if azimuth != nil {
            diagnostics[slot, default: LinkDiagnostics()].everSawDirection = true
            diagnostics[slot, default: LinkDiagnostics()].lastDirectionAt = Date()
        }
    }

    func session(_ session: NISession,
                 didRemove nearbyObjects: [NINearbyObject],
                 reason: NINearbyObject.RemovalReason) {
        guard let slot = slot(of: session) else { return }
        readings[slot] = nil
        diagnostics[slot, default: LinkDiagnostics()].state =
            .lost(reason == .timeout ? "신호가 끊겼습니다" : "상대가 범위를 벗어났습니다")
        // A timeout means they walked out of UWB range; the GPS needle takes over.
        if reason == .timeout {
            connectedTokens[slot] = nil
            activeModes[slot] = nil
        }
    }

    func sessionWasSuspended(_ session: NISession) {
        guard let slot = slot(of: session) else { return }
        readings[slot] = nil
        diagnostics[slot, default: LinkDiagnostics()].state = .lost("앱이 백그라운드로 내려갔습니다")
    }

    func sessionSuspensionEnded(_ session: NISession) {
        // The peer token is still valid, so the stored configuration can resume.
        guard let slot = slot(of: session), let data = connectedTokens[slot] else { return }
        let mode = activeModes[slot] ?? .precise
        connectedTokens[slot] = nil
        activeModes[slot] = nil
        connect(peerSlot: slot, tokenData: data, mode: mode)
    }

    func session(_ session: NISession, didInvalidateWith error: Error) {
        guard let slot = slot(of: session) else { return }
        let token = connectedTokens[slot]
        let wasExtended = activeModes[slot] == .extended
        sessions[slot] = nil
        tokensToPublish[slot] = nil
        connectedTokens[slot] = nil
        activeModes[slot] = nil
        readings[slot] = nil
        diagnostics[slot, default: LinkDiagnostics()].state = .lost("세션이 종료됐습니다")
        diagnostics[slot, default: LinkDiagnostics()].lastError = error.localizedDescription

        // The likeliest reason a session dies right after starting is a peer
        // that cannot do extended range. Give that seat one plain-mode retry
        // rather than losing UWB with it altogether.
        guard wasExtended, let token else { return }
        extendedDistanceRefused.insert(slot)
        prepare(peerSlots: Array(sessions.keys) + [slot])
        connect(peerSlot: slot, tokenData: token, mode: .precise)
    }

    // MARK: - Helpers

    private func slot(of session: NISession) -> Int? {
        sessions.first { $0.value === session }?.key
    }

    /// NearbyInteraction reports the peer in the device's own axes: +x right,
    /// +y up, +z out of the screen towards the user. The compass wants degrees
    /// clockwise from the top of the screen, which is -z.
    static func azimuth(of direction: simd_float3?) -> Double? {
        guard let direction else { return nil }
        return Geo.normalized(Double(atan2(direction.x, -direction.z)) * 180 / .pi)
    }

}
