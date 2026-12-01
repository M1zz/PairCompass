import CoreLocation
import Observation
import SwiftUI

@MainActor
@Observable
final class AppModel {

    // MARK: - Dependencies

    let location = LocationService()
    let ranging = NearbyRangingService()
    let beacons = BeaconProximityService()
    let altitude = AltitudeService()
    let push = PushService.shared
    /// Built on first use, so demo mode never touches CloudKit at all — the
    /// app has to be usable before a container has been set up.
    /// `@ObservationIgnored` keeps it a real stored property so `lazy` is legal —
    /// the transport is never read as observable state anyway.
    @ObservationIgnored private lazy var cloudKit = CloudKitSyncService()
    private let demo = DemoSyncService()

    private var service: BeaconSyncService { isDemoMode ? demo : cloudKit }

    // MARK: - Persisted settings

    var displayName: String {
        didSet { defaults.set(displayName, forKey: Key.displayName) }
    }

    /// Identifies this install so a seat can be reclaimed after a restart.
    private(set) var memberID: String

    /// The code every member of the group types in. Empty when not in a group.
    private(set) var groupCode: String {
        didSet { defaults.set(groupCode, forKey: Key.groupCode) }
    }

    /// My seat, 1...4. Zero while I have not claimed one.
    private(set) var mySlot: Int {
        didSet {
            defaults.set(mySlot, forKey: Key.mySlot)
            // A push only carries who sent it; the seat it was addressed to is
            // implied by the subscription, so the receiver has to know its own.
            push.mySlot = mySlot
        }
    }

    var isSharing: Bool {
        didSet {
            defaults.set(isSharing, forKey: Key.isSharing)
            guard isSharing != oldValue else { return }
            if isSharing {
                lastPublishedCoordinate = nil
                Task { await refreshNow() }
            } else {
                // Turning it off pauses the whole exchange, not just my upload:
                // no publish, no fetch, no UWB. The screen dims to say so.
                ranging.stopAll()
                beacons.stop()
                Task { await withdraw() }
            }
        }
    }

    var isDemoMode: Bool {
        didSet {
            defaults.set(isDemoMode, forKey: Key.demoMode)
            guard isDemoMode != oldValue else { return }
            resetLiveState()
        }
    }

    /// How the imaginary members move. Only meaningful while `isDemoMode`.
    var demoScenario: DemoScenario {
        didSet {
            defaults.set(demoScenario.rawValue, forKey: Key.demoScenario)
            guard demoScenario != oldValue else { return }
            demo.scenario = demoScenario
            resetLiveState()
        }
    }

    /// Demo group size including me, 2...4.
    var demoMemberCount: Int {
        didSet {
            demoMemberCount = min(max(demoMemberCount, 2), GroupSlot.capacity)
            defaults.set(demoMemberCount, forKey: Key.demoMemberCount)
            guard demoMemberCount != oldValue else { return }
            demo.memberCount = demoMemberCount
            resetLiveState()
        }
    }

    // MARK: - Live state

    /// Everyone in the group except me, ordered by seat.
    private(set) var others: [BeaconSnapshot] = []
    /// The member the big readout follows. Nil means "the closest one".
    var focusedSlot: Int?
    private(set) var syncStatus: SyncStatus = .idle
    private(set) var lastPublishAt: Date?
    private(set) var lastFetchAt: Date?

    /// When each seat was last poked, so the button can go quiet for a while.
    private(set) var lastPokeSentAt: [Int: Date] = [:]
    /// Why the last poke or subscription failed, for the 그룹 탭.
    private(set) var pokeError: String?

    /// Stands in for the magnetometer on hardware that has none (the Simulator).
    /// The compass screen lets you drag the dial to change it.
    private(set) var simulatedHeading: Double = 0

    enum SyncStatus: Equatable {
        case idle
        case working
        case ok
        case failed(String)
    }

    /// Whether the gap to a member is opening or closing between two fetches.
    enum DistanceTrend {
        case closer
        case farther
        case steady
        case unknown
    }

    /// Everything the compass needs about one other member, in one value.
    struct Member: Identifiable {
        var snapshot: BeaconSnapshot
        var color: Color
        /// Absolute bearing from me, degrees from true north. Nil without a fix.
        var bearing: Double?
        /// Metres, from GPS.
        var distance: CLLocationDistance?
        /// Where to draw the arrow on screen, degrees clockwise from the top.
        var needleAngle: Double?
        /// A UWB fix, when we are close enough to have one.
        var nearby: NearbyReading?
        /// Bluetooth proximity — coarse, but available on every iPhone and far
        /// better than GPS once the gap is down to a few metres.
        var beacon: BeaconProximity?
        /// Above or below me, from the two barometers. Nil when either phone
        /// has no barometer or has not reported one yet.
        var height: HeightRelation?
        var trend: DistanceTrend

        var id: Int { snapshot.slot }
        var slot: Int { snapshot.slot }
        var name: String { snapshot.displayName }
        /// True while the arrow is being driven by UWB instead of GPS.
        var isPrecise: Bool { nearby?.isFresh == true }
        /// True while Bluetooth is supplying the distance. Coarse, not precise.
        var isBluetoothRanged: Bool { !isPrecise && beacon?.isFresh == true }
        /// The best distance we have, in order of how much it can be trusted:
        /// UWB, then Bluetooth, then GPS.
        var bestDistance: CLLocationDistance? {
            if let nearby, nearby.isFresh { return nearby.distance }
            if let beacon, beacon.isFresh { return beacon.distance }
            return distance
        }
        /// GPS cannot be trusted for the last few metres.
        var isWithinGPSNoise: Bool {
            guard !isPrecise, !isBluetoothRanged, let distance else { return false }
            return distance < max(2 * snapshot.horizontalAccuracy, 25)
        }
    }

    // MARK: - Private

    private let defaults = UserDefaults.standard
    private var loop: Task<Void, Never>?
    private var lastPublishedCoordinate: CLLocationCoordinate2D?
    private var previousDistances: [Int: CLLocationDistance] = [:]
    private var trends: [Int: DistanceTrend] = [:]
    /// The group and seat the live poke subscription was built for, so it is
    /// only rebuilt when one of them actually changes.
    private var pokeSubscriptionKey: String?
    /// Per-seat barometer offset, learned while standing next to each other.
    private var pressureBias: [Int: Double] = [:]

    /// Beyond this we do not bother waking the UWB radio. U2 hardware reaches
    /// far enough that the gate has to open much wider, and GPS error at that
    /// range is itself tens of metres, so the gate allows for it.
    private var rangingRange: CLLocationDistance {
        ranging.supportsExtendedDistance ? 200 : 80
    }
    /// Inside this the screen switches to close-range finding. Deliberately not
    /// widened with the radio: a full-screen finder makes no sense at 60 m.
    let precisionRange: CLLocationDistance = 15

    /// Used only in demo mode when the simulator has no fix yet (POSTECH, Pohang).
    private let demoFallback = CLLocationCoordinate2D(latitude: 36.0104, longitude: 129.3223)

    private enum Key {
        static let displayName = "displayName"
        static let memberID = "memberID"
        static let groupCode = "groupCode"
        static let mySlot = "mySlot"
        static let isSharing = "isSharing"
        static let demoMode = "demoMode"
        static let demoScenario = "demoScenario"
        static let demoMemberCount = "demoMemberCount"
    }

    init() {
        let defaults = UserDefaults.standard
        displayName = defaults.string(forKey: Key.displayName) ?? "나"
        memberID = defaults.string(forKey: Key.memberID) ?? UUID().uuidString
        groupCode = defaults.string(forKey: Key.groupCode) ?? ""
        mySlot = defaults.integer(forKey: Key.mySlot)
        isSharing = defaults.object(forKey: Key.isSharing) as? Bool ?? true
        // Demo mode is on for the very first launch so the app is usable
        // before CloudKit has been wired up.
        isDemoMode = defaults.object(forKey: Key.demoMode) as? Bool ?? true
        demoScenario = defaults.string(forKey: Key.demoScenario)
            .flatMap(DemoScenario.init(rawValue:)) ?? .approaching
        demoMemberCount = (defaults.object(forKey: Key.demoMemberCount) as? Int) ?? 3

        defaults.set(memberID, forKey: Key.memberID)
        demo.scenario = demoScenario
        demo.memberCount = demoMemberCount
        demo.anchorProvider = { [weak self] in self?.myCoordinate }

        // A stored property assignment does not run `didSet`, so the seat has
        // to be handed over by hand the first time.
        push.mySlot = mySlot
        push.onPokeOpened = { [weak self] poke in self?.handleOpenedPoke(poke) }
    }

    // MARK: - Derived values used by the compass

    var myCoordinate: CLLocationCoordinate2D? {
        if let coordinate = location.location?.coordinate { return coordinate }
        return isDemoMode ? demoFallback : nil
    }

    /// The way the phone faces: the magnetometer, or the draggable stand-in in demo mode.
    var effectiveHeading: Double? {
        if let heading = location.heading { return heading }
        return isDemoMode ? simulatedHeading : nil
    }

    /// True when the dial is being driven by a finger rather than the magnetometer.
    var usesSimulatedHeading: Bool {
        isDemoMode && location.heading == nil
    }

    var isInGroup: Bool { PairingCode.isComplete(groupCode) && mySlot != 0 }

    var myColor: Color { GroupSlot.color(for: mySlot) }

    var formattedGroupCode: String { PairingCode.formatted(groupCode) }

    /// The whole group as the compass sees it, ordered by seat.
    var members: [Member] {
        others.map { snapshot in
            let bearing = myCoordinate.map { Geo.bearing(from: $0, to: snapshot.coordinate) }
            let distance = myCoordinate.map { Geo.distance(from: $0, to: snapshot.coordinate) }
            let nearby = ranging.readings[snapshot.slot]
            let beacon = beacons.readings[snapshot.slot]

            // A UWB direction is already relative to the phone, so it needs no
            // heading correction — that is exactly why it survives up close.
            let angle: Double?
            if let nearby, nearby.isFresh, let azimuth = nearby.azimuth {
                angle = azimuth
            } else if let bearing {
                angle = Geo.normalized(bearing - (effectiveHeading ?? 0))
            } else {
                angle = nil
            }

            return Member(snapshot: snapshot,
                          color: GroupSlot.color(for: snapshot.slot),
                          bearing: bearing,
                          distance: distance,
                          needleAngle: angle,
                          nearby: nearby,
                          beacon: beacon,
                          height: heightRelation(to: snapshot),
                          trend: trends[snapshot.slot] ?? .unknown)
        }
    }

    /// The member the readout is about: the pinned one, else the closest one
    /// still on the air. A seat that went quiet keeps its row in the list but
    /// must not hijack the compass.
    var focusedMember: Member? {
        let all = members
        if let focusedSlot, let pinned = all.first(where: { $0.slot == focusedSlot }) {
            return pinned
        }
        return all
            .filter { !$0.snapshot.isExpired }
            .min { lhs, rhs in
                (lhs.bestDistance ?? .greatestFiniteMagnitude) < (rhs.bestDistance ?? .greatestFiniteMagnitude)
            }
    }

    /// True when the focused member is close enough that the finder screen helps.
    var isCloseRange: Bool {
        guard let distance = focusedMember?.bestDistance else { return false }
        return distance <= precisionRange
    }

    /// True when the phone is pointing at the focused member within a few degrees.
    var isAligned: Bool {
        guard let angle = focusedMember?.needleAngle else { return false }
        return min(angle, 360 - angle) < 6
    }

    var shareMessage: String {
        """
        [서로나침반] 그룹 코드는 \(formattedGroupCode) 입니다.
        앱에서 이 코드를 입력하면 서로 어디 있는지 화살표로 보여요.
        """
    }

    // MARK: - Lifecycle

    func start() {
        location.requestAuthorization()
        location.start()
        altitude.start()
        push.clearBadge()
        // A tap that cold-launched the app arrives before this model exists, so
        // the poke waits in the buffer until there is somebody to act on it.
        if let poke = push.openedPoke { handleOpenedPoke(poke) }
        Task { await push.refreshAuthorizationStatus() }
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                let interval = self?.pollInterval ?? 8
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    /// Every tick is a round trip over the network — cellular, when there is no
    /// Wi-Fi — so it slows down when a fast one would not tell anyone anything.
    var pollInterval: TimeInterval {
        let all = members
        // UWB carries the last few metres by itself and costs no data.
        if all.contains(where: { $0.isPrecise }) { return 10 }
        guard let distance = all.compactMap(\.distance).min() else { return 8 }
        if distance < 300 { return 4 }
        if distance < 2_000 { return 8 }
        return 15
    }

    /// Rough hourly cost of the current polling rate, for the note in 그룹 탭.
    /// A fetch every tick, plus a publish at most twice a minute.
    var estimatedHourlyMegabytes: Double {
        let requestsPerHour = 3_600 / pollInterval + 120
        let kilobytesPerRequest = 2.5
        return requestsPerHour * kilobytesPerRequest / 1_024
    }

    func pause() {
        loop?.cancel()
        loop = nil
        location.stop()
        altitude.stop()
        ranging.stopAll()
    }

    // MARK: - Group membership

    /// Starts a brand new group and takes the first seat.
    func createGroup() async {
        groupCode = PairingCode.generate()
        mySlot = 1
        resetLiveState()
        await refreshNow()
    }

    /// Joins an existing group, taking the first free seat.
    func joinGroup(code: String) async {
        let sanitized = PairingCode.sanitize(code)
        guard PairingCode.isComplete(sanitized) else { return }

        groupCode = sanitized
        mySlot = 0
        resetLiveState()

        syncStatus = .working
        do {
            let existing = try await service.fetchGroup(code: sanitized)
            if let mine = existing.first(where: { $0.memberID == memberID }) {
                // Reclaiming the seat I had before.
                mySlot = mine.slot
            } else {
                let taken = Set(existing.filter { !$0.isExpired }.map(\.slot))
                guard let free = GroupSlot.all.first(where: { !taken.contains($0) }) else {
                    syncStatus = .failed(SyncError.groupFull.localizedDescription)
                    groupCode = ""
                    return
                }
                mySlot = free
            }
            syncStatus = .ok
            await refreshNow()
        } catch {
            syncStatus = .failed(error.localizedDescription)
        }
    }

    func leaveGroup() async {
        await withdraw()
        // Otherwise a group I have left keeps ringing this phone.
        try? await service.unsubscribeFromPokes()
        groupCode = ""
        mySlot = 0
        resetLiveState()
    }

    func regenerateGroupCode() async {
        await withdraw()
        await createGroup()
    }

    // MARK: - Sync

    func refreshNow() async {
        await publishIfNeeded(force: true)
        await fetchGroup()
        await refreshPokeSubscription()
    }

    // MARK: - 콕 찌르기

    /// How long a seat stays un-pokeable after being poked. The group code is
    /// the only secret here, so anyone holding it can ring somebody's phone —
    /// a cooldown is the difference between a nudge and a doorbell prank.
    let pokeCooldown: TimeInterval = 60

    func pokeCooldownRemaining(slot: Int) -> TimeInterval {
        guard let last = lastPokeSentAt[slot] else { return 0 }
        return max(0, pokeCooldown - Date().timeIntervalSince(last))
    }

    func canPoke(slot: Int) -> Bool {
        isInGroup && pokeCooldownRemaining(slot: slot) == 0
    }

    /// Rings one member's phone even though their app is closed. Works whether
    /// or not *I* am sharing: "where are you" is exactly the question you ask
    /// when the compass has nothing to show yet.
    func sendPoke(to slot: Int) async {
        guard canPoke(slot: slot) else { return }
        // The demo answers with a notification to this very phone, so it needs
        // my own permission. A real poke does not — that is the recipient's.
        if isDemoMode, push.authorizationStatus == .notDetermined {
            await push.requestAuthorization()
        }
        let poke = Poke(groupCode: groupCode,
                        fromSlot: mySlot,
                        toSlot: slot,
                        fromName: displayName.isEmpty ? "친구" : displayName,
                        sentAt: Date())
        // Start the cooldown before the round trip, so an impatient double tap
        // cannot send two.
        lastPokeSentAt[slot] = Date()
        do {
            try await service.sendPoke(poke)
            pokeError = nil
        } catch {
            lastPokeSentAt[slot] = nil
            pokeError = error.localizedDescription
        }
    }

    /// Somebody poked me and I tapped the banner. The useful reply is not a
    /// message — it is becoming findable — so this turns sharing on, pins the
    /// person who asked, and fetches at once.
    private func handleOpenedPoke(_ poke: Poke) {
        guard poke.groupCode.uppercased() == groupCode.uppercased() else { return }
        push.openedPoke = nil
        if !isSharing { isSharing = true }
        if GroupSlot.all.contains(poke.fromSlot) { focusedSlot = poke.fromSlot }
        Task { await refreshNow() }
    }

    /// Asks for notification permission, then stands up the subscription. Called
    /// from the 그룹 탭 rather than at launch: a permission sheet on first run,
    /// before the app has explained itself, is the fastest way to get refused.
    func enablePokes() async {
        await push.requestAuthorization()
        await refreshPokeSubscription()
    }

    /// Idempotent, and cheap when nothing changed — so the loop can just call it.
    private func refreshPokeSubscription() async {
        guard isInGroup, !isDemoMode, push.isAuthorized else { return }
        let key = "\(groupCode)-\(mySlot)"
        guard pokeSubscriptionKey != key else { return }
        do {
            try await service.subscribeToPokes(groupCode: groupCode, slot: mySlot)
            pokeSubscriptionKey = key
            pokeError = nil
        } catch {
            // Not worth failing anything over: the 그룹 탭 reports it and the
            // next tick tries again.
            pokeError = error.localizedDescription
        }
    }

    /// True when a poke sent to this phone would actually arrive.
    var canReceivePokes: Bool {
        isDemoMode ? push.isAuthorized : (push.canReceivePokes && pokeSubscriptionKey != nil)
    }

    // MARK: - Demo

    /// One tap: switch to the fake transport, join the demo group, and fetch
    /// immediately so the arrows appear without waiting for the loop.
    func startDemo() {
        isDemoMode = true
        groupCode = DemoSyncService.groupCode
        mySlot = 1
        demo.reservedSlot = 1
        resetLiveState()
        Task { await refreshNow() }
    }

    func stopDemo() {
        if groupCode == DemoSyncService.groupCode {
            groupCode = ""
            mySlot = 0
        }
        isDemoMode = false
    }

    var isDemoGroup: Bool {
        isDemoMode && groupCode == DemoSyncService.groupCode
    }

    /// Drag on the dial stands in for physically turning the phone.
    func rotateSimulatedHeading(by degrees: Double) {
        simulatedHeading = Geo.normalized(simulatedHeading + degrees)
    }

    // MARK: - The loop

    private func tick() async {
        // The subscription is outside the sharing guard on purpose: being
        // pokeable is exactly what you want while you are *not* sharing.
        await refreshPokeSubscription()
        guard isSharing else { return }
        await publishIfNeeded(force: false)
        await fetchGroup()
    }

    private func publishIfNeeded(force: Bool) async {
        guard isInGroup, isSharing, let coordinate = myCoordinate else { return }

        if !force, let last = lastPublishedCoordinate, let publishedAt = lastPublishAt {
            let moved = Geo.distance(from: last, to: coordinate)
            let aged = Date().timeIntervalSince(publishedAt)
            // Skip the round trip when nothing meaningful changed.
            guard moved > 10 || aged > 30 else { return }
        }

        let snapshot = BeaconSnapshot(
            groupCode: groupCode,
            slot: mySlot,
            memberID: memberID,
            displayName: displayName.isEmpty ? "친구" : displayName,
            coordinate: coordinate,
            horizontalAccuracy: location.location?.horizontalAccuracy ?? -1,
            updatedAt: Date(),
            pressureKPa: myPressureKPa,
            nearbyTokens: ranging.tokensToPublish
        )

        syncStatus = .working
        do {
            try await service.publish(snapshot)
            lastPublishedCoordinate = coordinate
            lastPublishAt = Date()
            syncStatus = .ok
        } catch {
            syncStatus = .failed(error.localizedDescription)
        }
    }

    private func fetchGroup() async {
        guard isInGroup else { return }
        do {
            let all = try await service.fetchGroup(code: groupCode)
            // Identity is the member ID, never the seat: two phones can land on
            // the same seat, and filtering by seat would silently hide the very
            // person we are trying to find.
            others = all
                .filter { $0.memberID != memberID }
                .sorted { $0.slot < $1.slot }
            lastFetchAt = Date()
            await resolveSlotCollisionIfNeeded(against: all)
            updateTrends()
            updateRanging()
            calibrateBarometers()
            if case .failed = syncStatus { syncStatus = .ok }
        } catch {
            syncStatus = .failed(error.localizedDescription)
        }
    }

    /// Two people can claim the same seat — `createGroup` always takes seat 1,
    /// and a joiner sees a free seat until the creator's first beacon lands. A
    /// shared seat means a shared colour, so whoever claimed it later moves.
    private func resolveSlotCollisionIfNeeded(against all: [BeaconSnapshot]) async {
        guard isInGroup, !isDemoMode else { return }
        guard let squatter = all.first(where: { $0.slot == mySlot && $0.memberID != memberID })
        else { return }

        // The one who published first keeps the seat.
        if let mine = all.first(where: { $0.memberID == memberID }),
           mine.updatedAt < squatter.updatedAt {
            return
        }

        let taken = Set(all.filter { $0.memberID != memberID }.map(\.slot))
        guard let free = GroupSlot.all.first(where: { !taken.contains($0) }) else { return }

        await withdraw()
        mySlot = free
        ranging.stopAll()
        beacons.stop()
        await publishIfNeeded(force: true)
    }

    private func withdraw() async {
        guard isInGroup else { return }
        let service = self.service
        let code = groupCode
        let slot = mySlot
        ranging.stopAll()
        do {
            try await service.withdraw(groupCode: code, slot: slot)
            lastPublishAt = nil
            lastPublishedCoordinate = nil
        } catch {
            syncStatus = .failed(error.localizedDescription)
        }
    }

    private func resetLiveState() {
        others = []
        focusedSlot = nil
        previousDistances = [:]
        trends = [:]
        pressureBias = [:]
        lastPokeSentAt = [:]
        // Forces the subscription to be rebuilt for whatever group comes next.
        pokeSubscriptionKey = nil
        lastPublishedCoordinate = nil
        lastFetchAt = nil
        ranging.stopAll()
        beacons.stop()
        demo.reservedSlot = max(mySlot, 1)
        syncStatus = .idle
    }

    // MARK: - Floors

    /// My own barometer, or a fixed stand-in so the demo works in the Simulator.
    var myPressureKPa: Double? {
        if let pressure = altitude.pressureKPa { return pressure }
        return isDemoMode ? Self.demoBasePressure : nil
    }

    static let demoBasePressure: Double = 101.325

    /// True when the phone can answer "same floor?" at all.
    var canCompareFloors: Bool {
        altitude.isAvailable || isDemoMode
    }

    /// How high somebody is relative to me, corrected by whatever offset we
    /// learned while standing together.
    func heightRelation(to snapshot: BeaconSnapshot) -> HeightRelation? {
        guard let mine = myPressureKPa, let theirs = snapshot.pressureKPa else { return nil }
        let bias = pressureBias[snapshot.slot]
        let corrected = theirs + (bias ?? 0)
        return HeightRelation(
            meters: Barometry.heightDifference(minePressure: mine, theirPressure: corrected),
            isCalibrated: bias != nil
        )
    }

    /// Two barometers only agree once they have been compared side by side.
    /// A close-range fix is proof of "same height", so that is when we measure
    /// the offset — and we keep easing it while you stay together.
    private func calibrateBarometers() {
        guard let mine = myPressureKPa else { return }

        for member in members {
            guard let theirs = member.snapshot.pressureKPa else { continue }
            guard isCoLocated(member) else { continue }

            let observed = mine - theirs
            if let existing = pressureBias[member.slot] {
                // Ease towards the new reading so one noisy sample cannot ruin it.
                pressureBias[member.slot] = existing * 0.8 + observed * 0.2
            } else {
                pressureBias[member.slot] = observed
            }
        }
    }

    /// Close enough to be certain the two phones are at the same height.
    ///
    /// Only a true 3D distance can prove this. UWB measures the straight line
    /// through the building, so under 2.5 m nobody can be a floor away — floors
    /// are 3.5 m apart. A map distance proves nothing at all: the person one
    /// floor above you is standing two metres away on the map.
    private func isCoLocated(_ member: Member) -> Bool {
        guard let nearby = member.nearby, nearby.isFresh else { return false }
        return nearby.distance < 2.5
    }

    /// "우리 지금 같이 있어요" — the manual version, for phones without UWB.
    /// Tell it once while standing shoulder to shoulder and the floor readings
    /// become trustworthy for the rest of the outing.
    func calibrateHeight(with slot: Int) {
        guard let mine = myPressureKPa,
              let theirs = others.first(where: { $0.slot == slot })?.pressureKPa
        else { return }
        pressureBias[slot] = mine - theirs
    }

    func isHeightCalibrated(slot: Int) -> Bool {
        pressureBias[slot] != nil
    }

    /// Compares this fetch with the previous one. The 5 m dead zone keeps GPS
    /// jitter from flipping the label back and forth while nobody is moving.
    private func updateTrends() {
        guard let me = myCoordinate else {
            previousDistances = [:]
            trends = [:]
            return
        }
        var updated: [Int: DistanceTrend] = [:]
        for snapshot in others {
            let distance = Geo.distance(from: me, to: snapshot.coordinate)
            defer { previousDistances[snapshot.slot] = distance }

            guard let previous = previousDistances[snapshot.slot] else {
                updated[snapshot.slot] = .unknown
                continue
            }
            let delta = distance - previous
            if delta < -5 {
                updated[snapshot.slot] = .closer
            } else if delta > 5 {
                updated[snapshot.slot] = .farther
            } else {
                updated[snapshot.slot] = .steady
            }
        }
        trends = updated
    }

    /// Wakes UWB for the members who are close enough for it to reach, and
    /// fakes a reading in demo mode so the close-range screen can be tried out.
    private func updateRanging() {
        // Bluetooth needs no coordinates and no line of sight to the sky, so it
        // runs whenever there is a real group — it is the only thing that keeps
        // working on a phone with no UWB and a bad fix.
        if isInGroup, isSharing, !isDemoMode {
            beacons.start(groupCode: groupCode, slot: mySlot)
        } else {
            beacons.stop()
        }

        guard let me = myCoordinate else { return }

        // An abandoned seat still shows in the list, but its last known spot is
        // no reason to wake the radio.
        let nearbySlots = others.compactMap { snapshot -> Int? in
            guard !snapshot.isExpired else { return nil }
            return Geo.distance(from: me, to: snapshot.coordinate) <= rangingRange ? snapshot.slot : nil
        }

        if isDemoMode {
            for snapshot in others {
                let flat = Geo.distance(from: me, to: snapshot.coordinate)
                // UWB measures the straight line, so the fake reading has to
                // include the floor gap — otherwise the demo would claim 2 m to
                // someone two floors up, which is geometrically impossible.
                let rise = heightRelation(to: snapshot)?.meters ?? 0
                let distance = (flat * flat + rise * rise).squareRoot()
                guard distance <= precisionRange else {
                    ranging.setSimulatedReading(nil, forPeerSlot: snapshot.slot)
                    continue
                }
                // Pretend the UWB radio locked on: precise range, and a direction
                // that is already relative to the phone.
                let bearing = Geo.bearing(from: me, to: snapshot.coordinate)
                ranging.setSimulatedReading(
                    NearbyReading(distance: distance,
                                  azimuth: Geo.normalized(bearing - (effectiveHeading ?? 0)),
                                  source: .simulated,
                                  updatedAt: Date()),
                    forPeerSlot: snapshot.slot
                )
            }
            return
        }

        ranging.prepare(peerSlots: nearbySlots)
        for snapshot in others where nearbySlots.contains(snapshot.slot) {
            // They publish one token per seat; the one addressed to my seat is mine.
            guard let token = snapshot.nearbyTokens[mySlot] else { continue }
            // Extended range reaches much further but reports distance only, so
            // it is worth having while still far apart and actively harmful for
            // the last few metres, where the arrow is the whole point. Both
            // phones decide from the same pair of coordinates, so they agree.
            let mapDistance = Geo.distance(from: me, to: snapshot.coordinate)
            let mode = ranging.preferredMode(forPeerSlot: snapshot.slot, mapDistance: mapDistance)
            ranging.connect(peerSlot: snapshot.slot, tokenData: token, mode: mode)
        }
    }
}
