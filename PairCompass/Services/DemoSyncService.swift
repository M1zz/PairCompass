import CoreLocation
import Foundation

/// In-memory transport for trying the app alone.
///
/// One imaginary partner sits about a thousand kilometres away. Every half
/// minute they spend a while turned towards you, so the whole moment — "they
/// are facing you", then "you are facing each other" — can be felt without a
/// second phone, an iCloud account or a network.
@MainActor
final class DemoSyncService: BeaconSyncService {

    /// The code the one-tap demo joins. Only store screenshots ever show it, so
    /// it looks like any other. Only uses `PairingCode.alphabet`.
    static let groupCode = "H7KM4QWP"
    static let partnerID = "demo-partner"

    static var partnerName: String { String(localized: "지훈") }

    /// Supplies "where am I right now" so the partner stays put relative to me.
    var anchorProvider: (() -> CLLocationCoordinate2D?)?
    /// Supplies my member ID, so the partner can turn towards me.
    var myMemberIDProvider: (() -> String)?

    /// My own seat, left empty until I publish rather than filled with a stranger.
    var reservedSlot: Int = 1

    /// Store screenshots and the review recording: pins the partner facing me
    /// (true) or away (false). nil follows the cycle.
    var forcedFacing: Bool?

    private var storage: [String: BeaconSnapshot] = [:]
    private let startedAt = Date()

    /// Seconds per cycle, and how long of it the partner spends facing away.
    private let cycle: TimeInterval = 30
    private let lookingAway: TimeInterval = 8

    func publish(_ snapshot: BeaconSnapshot) async throws {
        storage[key(snapshot.groupCode, snapshot.slot)] = snapshot
    }

    /// The demo partner is imaginary; nobody to ask to update.
    var recordsAppBuild: Bool { false }

    func fetchGroupState(code: String) async throws -> GroupState {
        var stored = GroupSlot.all.compactMap { storage[key(code, $0)] }
        let partnerSlot = reservedSlot == 2 ? 1 : 2
        if let anchor = anchorProvider?() {
            stored.append(partner(code: code, slot: partnerSlot, around: anchor))
        }
        stored.sort { $0.slot < $1.slot }
        return GroupState(
            beacons: stored.filter(\.hasLocation),
            claims: stored.map {
                SeatClaim(slot: $0.slot, memberID: $0.memberID, displayName: $0.displayName,
                          updatedAt: $0.updatedAt, hasLocation: $0.hasLocation)
            })
    }

    func withdraw(groupCode: String, slot: Int, memberID: String) async throws {
        storage[key(groupCode, slot)] = nil
    }

    // MARK: - Invitations

    /// There is nobody on the other end, so the partner answers: a local
    /// notification a few seconds later, as if they had asked back.
    func sendPoke(_ poke: Poke) async throws {
        // The imaginary partner answers an invitation; a 보고 있어요 needs no answer.
        guard poke.kind == .invite else { return }
        try await PushService.scheduleLocalPoke(fromName: Self.partnerName,
                                                fromSlot: poke.toSlot,
                                                groupCode: poke.groupCode,
                                                after: 3)
    }

    func syncPokeSubscriptions(_ seats: [Seat]) async throws {}

    // MARK: - 만나기 약속

    private var meetups: [String: Meetup] = [:]

    /// The partner takes a moment to see it, then says yes.
    func fetchMeetups(ids: [String]) async throws -> [Meetup] {
        for (id, meetup) in meetups where Date().timeIntervalSince(meetup.changedAt) > 4 {
            if let answer = meetup.accepted(by: Self.partnerID) { meetups[id] = answer }
        }
        return ids.compactMap { meetups[$0] }
    }

    func saveMeetup(_ meetup: Meetup) async throws {
        meetups[meetup.id] = meetup
    }

    // MARK: - The imaginary partner

    private func key(_ code: String, _ slot: Int) -> String {
        "\(code.uppercased())-\(slot)"
    }

    private func partner(code: String, slot: Int, around anchor: CLLocationCoordinate2D) -> BeaconSnapshot {
        let phase = Date().timeIntervalSince(startedAt).truncatingRemainder(dividingBy: cycle)
        let isFacingMe = forcedFacing ?? (phase >= lookingAway)
        return BeaconSnapshot(
            groupCode: code.uppercased(),
            slot: slot,
            memberID: Self.partnerID,
            displayName: Self.partnerName,
            coordinate: Geo.coordinate(from: anchor, bearing: 118, distance: 1_150_000),
            updatedAt: Date(),
            facingMemberID: isFacingMe ? myMemberIDProvider?() : nil,
            signalTo: echoAt.flatMap { at in
                guard at <= Date(), let me = myMemberIDProvider?() else { return nil }
                return SignalTag.make(to: me, burst: echoBurst, count: echoCount)
            },
            signalAt: echoAt.flatMap { $0 <= Date() ? $0 : nil }
        )
    }

    /// The pretend partner taps back a moment after I tap, so the demo shows a
    /// signal arriving too.
    private var echoAt: Date?
    private var echoCount = 0
    private var echoBurst = 0

    /// Every tap is echoed, so a burst comes back as a burst.
    func echoSignal(from slot: Int) {
        if let echoAt, Date().timeIntervalSince(echoAt) > 3 {
            echoBurst += 1
            echoCount = 0
        }
        echoCount += 1
        echoAt = Date().addingTimeInterval(1.5)
    }

    func accountName() async -> String? { nil }
}
