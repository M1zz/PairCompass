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

    /// Live readings keyed by the peer's seat number.
    private(set) var readings: [Int: NearbyReading] = [:]

    /// The tokens to publish, keyed by the peer seat each one is meant for.
    private(set) var tokensToPublish: [Int: Data] = [:]

    /// False on the Simulator and on hardware without a U1/U2 chip.
    let isSupported: Bool = NISession.deviceCapabilities.supportsPreciseDistanceMeasurement

    /// U2 hardware (iPhone 15 Pro and later) can range far past the ~10 m the
    /// U1 manages — this is what lets UWB cover the awkward stretch where GPS
    /// is already too coarse to be useful.
    let supportsExtendedDistance: Bool = NISession.deviceCapabilities.supportsExtendedDistanceMeasurement

    private var sessions: [Int: NISession] = [:]
    /// Peer seats we have already started ranging with, so tokens are not re-run.
    private var connectedTokens: [Int: Data] = [:]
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
        }
        // Drop sessions for seats that left the group.
        for (slot, session) in sessions where !peerSlots.contains(slot) {
            session.invalidate()
            sessions[slot] = nil
            tokensToPublish[slot] = nil
            connectedTokens[slot] = nil
            readings[slot] = nil
        }
    }

    /// Starts (or restarts) ranging with the peer sitting in `slot`.
    func connect(peerSlot slot: Int, tokenData: Data) {
        guard isSupported, connectedTokens[slot] != tokenData else { return }
        guard let session = sessions[slot] else { return }
        guard let token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NIDiscoveryToken.self,
                                                                  from: tokenData) else { return }
        connectedTokens[slot] = tokenData

        let configuration = NINearbyPeerConfiguration(peerToken: token)
        // Both ends have to be able to do it; if the peer cannot, the session
        // invalidates and `didInvalidateWith` retries this seat in plain mode.
        if supportsExtendedDistance && !extendedDistanceRefused.contains(slot) {
            configuration.isExtendedDistanceMeasurementEnabled = true
        }
        session.run(configuration)
    }

    func stopAll() {
        for session in sessions.values { session.invalidate() }
        sessions.removeAll()
        tokensToPublish.removeAll()
        connectedTokens.removeAll()
        readings.removeAll()
        extendedDistanceRefused.removeAll()
    }

    /// Feeds the demo a reading so the close-range screen can be experienced
    /// without two UWB phones in the same room.
    func setSimulatedReading(_ reading: NearbyReading?, forPeerSlot slot: Int) {
        readings[slot] = reading
    }

    // MARK: - NISessionDelegate

    func session(_ session: NISession, didUpdate nearbyObjects: [NINearbyObject]) {
        guard let slot = slot(of: session), let object = nearbyObjects.first else { return }
        guard let distance = object.distance else { return }

        readings[slot] = NearbyReading(distance: Double(distance),
                                       azimuth: Self.azimuth(of: object.direction),
                                       source: .ultraWideband,
                                       updatedAt: Date())
    }

    func session(_ session: NISession,
                 didRemove nearbyObjects: [NINearbyObject],
                 reason: NINearbyObject.RemovalReason) {
        guard let slot = slot(of: session) else { return }
        readings[slot] = nil
        // A timeout means they walked out of UWB range; the GPS needle takes over.
        if reason == .timeout {
            connectedTokens[slot] = nil
        }
    }

    func sessionWasSuspended(_ session: NISession) {
        guard let slot = slot(of: session) else { return }
        readings[slot] = nil
    }

    func sessionSuspensionEnded(_ session: NISession) {
        // The peer token is still valid, so the stored configuration can resume.
        guard let slot = slot(of: session), let data = connectedTokens[slot] else { return }
        connectedTokens[slot] = nil
        connect(peerSlot: slot, tokenData: data)
    }

    func session(_ session: NISession, didInvalidateWith error: Error) {
        guard let slot = slot(of: session) else { return }
        let token = connectedTokens[slot]
        sessions[slot] = nil
        tokensToPublish[slot] = nil
        connectedTokens[slot] = nil
        readings[slot] = nil

        // The likeliest reason a session dies right after starting is a peer
        // that cannot do extended range. Give that seat one plain-mode retry
        // rather than losing UWB with it altogether.
        let wasExtended = supportsExtendedDistance && !extendedDistanceRefused.contains(slot)
        guard wasExtended, let token else { return }
        extendedDistanceRefused.insert(slot)
        prepare(peerSlots: Array(sessions.keys) + [slot])
        connect(peerSlot: slot, tokenData: token)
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
