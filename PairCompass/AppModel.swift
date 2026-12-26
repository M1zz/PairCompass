import CoreLocation
import LeeoKit
import Observation
import SwiftUI
import WidgetKit

@MainActor
@Observable
final class AppModel {

    /// The one model. Siri · Shortcuts run in this same process and read the
    /// same group, so there is never a second copy of the state.
    static let shared = AppModel()

    // MARK: - Dependencies

    let location = LocationService()
    let push = PushService.shared
    /// Built on first use, so the demo never touches CloudKit at all.
    /// Internal so a test can stand in for the server.
    @ObservationIgnored lazy var cloudKit: BeaconSyncService = CloudKitSyncService()
    /// Internal, not private, so the core-feature test can pin the partner.
    let demo = DemoSyncService()
    private let history = FacingHistory()

    private var service: BeaconSyncService { isDemoMode ? demo : cloudKit }

    /// Consent to the location terms, and the record of who received my position.
    let ledger: LocationLedger
    /// 만나기 약속 in all my groups.
    @ObservationIgnored private(set) lazy var meetups = MeetupBook(
        defaults: defaults,
        service: { [unowned self] in service },
        pairs: { [unowned self] in meetupPairs },
        me: { [unowned self] in (memberID, myName) },
        isDemo: { [unowned self] in isDemoMode })

    // MARK: - Persisted settings

    var displayName: String {
        didSet { defaults.set(displayName, forKey: Key.displayName) }
    }

    /// Identifies this install so a seat can be reclaimed after a restart.
    private(set) var memberID: String

    /// Every group I am in, in the order I joined. The compass shows one of
    /// them at a time (`groupCode`); the rest still get my position, more slowly.
    private(set) var memberships: [Membership] {
        didSet { defaults.set(try? JSONEncoder().encode(memberships), forKey: Key.memberships) }
    }

    struct Membership: Codable, Equatable, Identifiable {
        var code: String
        var slot: Int
        /// The others' names as last seen, to tell groups apart in the switcher.
        var names: [String] = []
        /// What I call this group. Only on this phone; empty means the names.
        var name: String?
        /// When I came in. A kick from before this was for an earlier visit.
        var joinedAt: Date?
        /// Mine to keep only while I own the group: who I asked to leave
        /// (`GroupKick.Entry` strings). Published on my beacon in this group.
        var kicks: [String]?
        var id: String { code }

        var seat: Seat { Seat(groupCode: code, slot: slot) }

        var title: String {
            if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { return name }
            return defaultTitle
        }

        /// The others' names, or the code before anyone came.
        var defaultTitle: String {
            names.isEmpty ? PairingCode.formatted(code) : names.joined(separator: " · ")
        }
    }

    /// The group on the compass now. Empty when not in a group.
    private(set) var groupCode: String {
        didSet {
            defaults.set(groupCode, forKey: Key.groupCode)
            if !isDemoMode { SharedStore.groupCode = groupCode; reloadWidgets() }
        }
    }

    /// My seat, 1...4. Zero while I have not claimed one.
    private(set) var mySlot: Int {
        didSet {
            defaults.set(mySlot, forKey: Key.mySlot)
            if let index = memberships.firstIndex(where: { $0.code == groupCode }),
               memberships[index].slot != mySlot {
                memberships[index].slot = mySlot
            }
            // A push only carries who sent it; the seat it was addressed to is
            // implied by the subscription, so the receiver has to know its own.
            push.mySlot = mySlot
        }
    }

    /// The one switch. Off means nothing is sent or fetched and my position is
    /// deleted from the group.
    var isSharing: Bool {
        didSet {
            defaults.set(isSharing, forKey: Key.isSharing)
            SharedStore.isSharing = isSharing && ledger.hasConsent
            guard isSharing != oldValue else { return }
            if isSharing {
                Task { await refreshNow() }
            } else {
                facingMemberID = nil
                isMutual = false
                Task { await holdSeatsEverywhere() }
            }
        }
    }

    private(set) var isDemoMode: Bool {
        didSet {
            defaults.set(isDemoMode, forKey: Key.demoMode)
            // The widget only ever shows a real group.
            if isDemoMode { SharedStore.groupCode = "" } else { SharedStore.groupCode = groupCode }
        }
    }

    // MARK: - Live state

    /// Everyone in the group except me, ordered by seat.
    private(set) var others: [BeaconSnapshot] = []
    /// The one person the compass is about. Nil means "the last one I chose
    /// in this group", else the first one on the air.
    var focusedSlot: Int? {
        didSet {
            if let focusedSlot, !isDemoMode, !groupCode.isEmpty {
                var saved = defaults.dictionary(forKey: Self.focusedSlotsKey) as? [String: Int] ?? [:]
                saved[groupCode] = focusedSlot
                defaults.set(saved, forKey: Self.focusedSlotsKey)
            }
            updateFacing()
        }
    }
    private static let focusedSlotsKey = "focusedSlots"
    private(set) var syncStatus: SyncStatus = .idle

    /// Whom my phone is turned towards right now, by member ID.
    private(set) var facingMemberID: String?
    /// True while the focused member and I are turned towards each other.
    private(set) var isMutual = false
    /// When the current mutual moment began.
    private(set) var mutualSince: Date?
    /// Days on which a mutual moment happened, on this phone.
    private(set) var facedDayCount = 0 {
        didSet {
            guard !isScreenshotScene, facedDayCount != oldValue else { return }
            SharedStore.facedDayCount = facedDayCount
            reloadWidgets()
        }
    }

    /// Every time somebody turned towards me that this phone saw — in the app
    /// or from the widget while the app was closed. Pro shows the whole list.
    private(set) var looks = SharedStore.looks

    /// Everyone met in this group so far. A member who switches sharing off
    /// deletes their record, and without this there would be nobody left on
    /// screen to invite — at exactly the moment an invitation is for.
    private(set) var knownMembers: [KnownMember] {
        didSet { defaults.set(try? JSONEncoder().encode(knownMembers), forKey: Key.knownMembers(groupCode)) }
    }

    struct KnownMember: Codable, Equatable, Identifiable {
        var memberID: String
        var slot: Int
        var name: String
        var id: Int { slot }
    }

    /// Members I have met who are not on the air right now.
    var absentMembers: [KnownMember] {
        knownMembers.filter { known in !others.contains { $0.slot == known.slot } }
    }

    /// When each seat was last invited, so the button can go quiet for a while.
    private(set) var lastPokeSentAt: [Int: Date] = [:]
    private(set) var pokeError: String?

    /// Stands in for the magnetometer on hardware that has none (the Simulator).
    private(set) var simulatedHeading: Double = 0

    enum SyncStatus: Equatable {
        case idle
        case working
        case ok
        case failed(String)
    }

    /// Everything the compass needs about one other member, in one value.
    struct Member: Identifiable {
        var snapshot: BeaconSnapshot
        var color: Color
        /// Metres along the Earth's surface. Nil without a fix.
        var distance: CLLocationDistance?
        /// Where to draw the arrow on screen, degrees clockwise from the top.
        var needleAngle: Double?
        /// True while they are turned towards me.
        var isFacingMe: Bool
        /// Closer than this, the arrow is a rough guess. It is still drawn.
        var directionFloor: CLLocationDistance

        var id: Int { snapshot.slot }
        var slot: Int { snapshot.slot }
        var memberID: String { snapshot.memberID }
        var name: String {
            snapshot.displayName.isEmpty ? String(localized: "친구") : snapshot.displayName
        }
        /// So close that the blurred positions only give a rough direction.
        /// The arrow stays; the screen just says it is rough.
        static let closeSlack: Double = 50

        var isRoughDirection: Bool {
            (distance ?? .greatestFiniteMagnitude) < directionFloor
        }
        /// How many degrees the arrow itself may be off, from how rough the
        /// positions are at this distance. Facing allows for it. Up close the
        /// arrow is a guess anyway, so turning roughly their way is enough:
        /// near each other, facing should be easy, not impossible.
        var directionSlack: Double {
            if isRoughDirection { return Self.closeSlack }
            guard let distance, distance > 0 else { return 0 }
            let error = directionFloor / 2
            return min(atan(error / distance) * 180 / .pi, 15)
        }
    }

    // MARK: - Tuning

    /// Turning within this many degrees of someone counts as facing them; a
    /// wider band to leave again, so a shaking hand does not flicker it.
    private let facingEnter: Double = 10
    private let facingLeave: Double = 18

    // MARK: - Private

    private let defaults: UserDefaults
    private var loop: Task<Void, Never>?
    private var lastPublishAt: Date?
    private var lastPublishedCoordinate: CLLocationCoordinate2D?
    private var lastPublishedFacing: String?
    private var isPublishing = false
    private var pokeSubscriptionKey: String?
    /// When each group off screen last got my position.
    private var backgroundPublishAt: [String: Date] = [:]
    /// Groups not on screen that have someone within `Geo.nearbyRange`, as of
    /// their last once-a-minute look; they get the fine grid too.
    private var backgroundNearby: [String: Bool] = [:]
    /// Someone in a group not on screen who is turned towards me, by group code.
    private var lookersElsewhere: [String: String] = [:]

    /// The first group not on screen where somebody is looking my way, and
    /// their name, so the compass can offer to switch there.
    var lookerElsewhere: (membership: Membership, name: String)? {
        for membership in memberships where membership.code != groupCode {
            if let name = lookersElsewhere[membership.code] {
                return (membership, name.isEmpty ? String(localized: "친구") : name)
            }
        }
        return nil
    }

    /// Used only in the demo when the device has no fix yet (Seoul City Hall).
    private let demoFallback = CLLocationCoordinate2D(latitude: 37.5663, longitude: 126.9779)

    private enum Key {
        static let displayName = "displayName"
        static let memberID = "memberID"
        static let groupCode = "groupCode"
        static let mySlot = "mySlot"
        static let isSharing = "isSharing"
        static let demoMode = "demoMode"
        /// One list per group. Builds with a single group kept it under the bare key.
        static func knownMembers(_ code: String) -> String { "knownMembers.\(code.uppercased())" }
        static let legacyKnownMembers = "knownMembers"
        static let strayMembersSettled = "strayMembersSettled"
        static let memberships = "memberships"
        static let lastFacingMemberID = "lastFacingMemberID"
        static let lastFacingAt = "lastFacingAt"
    }

    /// Whom I last turned towards and when. Published with every beacon so the
    /// other side still sees it after I turn away or close the app.
    private var lastFacingMemberID: String? {
        get { defaults.string(forKey: Key.lastFacingMemberID) }
        set { defaults.set(newValue, forKey: Key.lastFacingMemberID) }
    }
    private var lastFacingAt: Date? {
        get { defaults.object(forKey: Key.lastFacingAt) as? Date }
        set { defaults.set(newValue, forKey: Key.lastFacingAt) }
    }

    /// A test brings its own store, so it never mixes into the person's groups.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        displayName = defaults.string(forKey: Key.displayName) ?? ""
        memberID = defaults.string(forKey: Key.memberID) ?? UUID().uuidString
        let code = defaults.string(forKey: Key.groupCode) ?? ""
        let slot = defaults.integer(forKey: Key.mySlot)
        let wasDemo = defaults.bool(forKey: Key.demoMode)
        groupCode = wasDemo ? DemoSyncService.groupCode : code
        mySlot = slot
        isSharing = defaults.object(forKey: Key.isSharing) as? Bool ?? true
        isDemoMode = wasDemo
        ledger = LocationLedger(defaults: defaults, isBypassed: Self.isScriptedLaunch)
        var saved = defaults.data(forKey: Key.memberships)
            .flatMap { try? JSONDecoder().decode([Membership].self, from: $0) } ?? []
        // Builds with a single group: that group becomes the first membership.
        if saved.isEmpty, !wasDemo, PairingCode.isComplete(code), slot != 0 {
            saved = [Membership(code: code, slot: slot)]
        }
        Self.settleLegacyKnownMembers(&saved, defaults)
        Self.settleStrayKnownMembers(&saved, defaults)
        defaults.set(try? JSONEncoder().encode(saved), forKey: Key.memberships)
        knownMembers = Self.loadKnownMembers(code, defaults)
        memberships = saved
        facedDayCount = history.dayCount

        defaults.set(memberID, forKey: Key.memberID)
        SharedStore.memberID = memberID
        SharedStore.isSharing = isSharing && ledger.hasConsent
        // People from before the terms: asked once, before anything else is sent.
        asksConsent = !ledger.hasConsent && isSharing && !saved.isEmpty && !wasDemo
        #if DEBUG
        // `-AskConsent YES`: the UI test of the consent screen.
        if defaults.bool(forKey: "AskConsent") { asksConsent = true }
        #endif
        location.mayStart = ledger.hasConsent
        if !isDemoMode { SharedStore.groupCode = groupCode }
        SharedStore.facedDayCount = facedDayCount
        demo.anchorProvider = { [weak self] in self?.myCoordinate }
        demo.myMemberIDProvider = { [weak self] in self?.memberID ?? "" }

        push.mySlot = mySlot
        push.onPokeOpened = { [weak self] poke in self?.handleOpenedPoke(poke) }
        push.onMeetupOpened = { [weak self] tap in self?.handleOpenedMeetup(tap) }
        push.onMeetupChanged = { [weak self] in Task { await self?.meetups.refresh() } }
        location.onHeadingChange = { [weak self] in
            MainActor.assumeIsolated { self?.updateFacing() }
        }
        applyScreenshotScene()
        #if DEBUG
        if defaults.bool(forKey: "AutoDemo") { autoDemoPending = true }
        #endif
    }

    // MARK: - App Review recording

    /// The tab the auto demo wants on screen; `RootView` follows it.
    private(set) var autoDemoTab: Int = 0
    private var autoDemoPending = false
    private var isAutoDemo = false

    /// `-AutoDemo YES` (debug builds only) plays the typical flow by itself, so
    /// the App Review recording is the same every time: welcome → try it on your
    /// own → turn toward the arrow → facing each other → ask to face → 그룹 탭
    /// → end the demo. The heading is turned by the app, as a finger dragging
    /// the dial would.
    private func runAutoDemo() async {
        isAutoDemo = true
        headingIsScripted = true
        groupCode = ""
        mySlot = 0
        isDemoMode = false
        resetLiveState()
        if displayName.isEmpty { displayName = String(localized: "나") }
        try? await Task.sleep(for: .seconds(3))
        startDemo()
        simulatedHeading = 20
        demo.forcedFacing = false               // they are not looking yet
        try? await Task.sleep(for: .seconds(4))
        if let partner = focusedMember { await sendPoke(to: partner.slot) }
        try? await Task.sleep(for: .seconds(3))
        demo.forcedFacing = true                // they answer and turn to me
        await refreshNow()
        try? await Task.sleep(for: .seconds(4))
        for _ in 0..<49 {                       // I turn too: 20° → 118°, about 5 s
            rotateSimulatedHeading(by: 2)
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .seconds(8))
        autoDemoTab = 1
        try? await Task.sleep(for: .seconds(4))
        await leaveGroup()
        try? await Task.sleep(for: .seconds(5))
    }

    // MARK: - Store screenshots

    /// Which tab to open on, for store screenshots only.
    private(set) var screenshotOpensGroupTab = false
    private var isScreenshotScene = false

    /// The app is driving itself for a recording or a store screenshot, so it
    /// must not stop to ask the person anything.
    var isScripted: Bool { isAutoDemo || isScreenshotScene }

    /// Known from the launch arguments, before the first screen is built: a
    /// store screenshot or the review recording must not have cards slide over it.
    static let isScriptedLaunch = UserDefaults.standard.string(forKey: "ScreenshotScene") != nil
        || UserDefaults.standard.bool(forKey: "AutoDemo")

    /// `-ScreenshotScene mutual|facingMe|aiming|group` sets up the demo in a
    /// fixed state, so store screenshots come out the same in every language.
    /// Only ever touches the demo — it never reaches the network.
    private func applyScreenshotScene() {
        guard let scene = defaults.string(forKey: "ScreenshotScene") else { return }
        isScreenshotScene = true
        headingIsScripted = true
        if displayName.isEmpty { displayName = String(localized: "나") }
        startDemo()
        demo.forcedFacing = scene == "mutual" || scene == "facingMe" || scene == "group" ? true : nil
        // The partner sits on bearing 118°, so facing them means heading 118.
        switch scene {
        case "mutual": simulatedHeading = 118
        case "facingMe": simulatedHeading = 52
        case "sulking": simulatedHeading = 298   // back turned on them
        default: simulatedHeading = 20
        }
        screenshotOpensGroupTab = scene == "group"
        facedDayCount = 23
    }

    // MARK: - Derived values

    var myCoordinate: CLLocationCoordinate2D? {
        if let coordinate = location.location?.coordinate { return coordinate }
        return isDemoMode ? demoFallback : nil
    }

    /// The app turns the dial itself (the review recording, a store screenshot,
    /// a test), so the real magnetometer must not overrule it. Without this the
    /// scripted demo only worked where there is no compass: the simulator.
    var headingIsScripted = false

    /// The way the phone faces: the magnetometer, or the draggable stand-in in the demo.
    var effectiveHeading: Double? {
        if !headingIsScripted, let heading = location.heading { return heading }
        return isDemoMode ? simulatedHeading : nil
    }

    /// True when the dial is being driven by a finger rather than the magnetometer.
    var usesSimulatedHeading: Bool {
        isDemoMode && location.heading == nil && !isScreenshotScene
    }

    var isInGroup: Bool { PairingCode.isComplete(groupCode) && mySlot != 0 }

    var myColor: Color { GroupSlot.color(for: mySlot) }

    var formattedGroupCode: String { PairingCode.formatted(groupCode) }

    /// What the compass calls the group on screen. The demo's code is not a
    /// real one, so it says what is going on instead of showing it.
    var groupTitle: String {
        if isDemoGroup {
            return isScreenshotScene ? DemoSyncService.partnerName : String(localized: "체험 중이에요")
        }
        return currentMembership?.title ?? formattedGroupCode
    }

    /// Nobody else has been here: once I leave, the code leads nowhere.
    var isAloneInGroup: Bool { others.isEmpty && knownMembers.isEmpty }

    var myName: String {
        displayName.isEmpty ? String(localized: "친구") : displayName
    }

    var members: [Member] {
        others.map { snapshot in
            let distance = myCoordinate.map { Geo.distance(from: $0, to: snapshot.coordinate) }
            let angle: Double? = myCoordinate.flatMap { me in
                effectiveHeading.map { heading in
                    Geo.normalized(Geo.bearing(from: me, to: snapshot.coordinate) - heading)
                }
            }
            return Member(snapshot: snapshot,
                          color: GroupSlot.color(for: snapshot.slot),
                          distance: distance,
                          needleAngle: angle,
                          isFacingMe: snapshot.isFacing(memberID),
                          directionFloor: directionFloor(for: snapshot))
        }
    }

    /// Their grid plus my own GPS error: inside that, any arrow would be a guess.
    private func directionFloor(for snapshot: BeaconSnapshot) -> CLLocationDistance {
        if Geo.isCoarse(snapshot.coordinate) { return Geo.coarseDirectionFloor }
        return Geo.fineDirectionFloor + (location.location?.horizontalAccuracy ?? 0)
    }

    /// Somebody in the group is close enough that the 500 m grid would hide
    /// the direction, so both sides send the finer one. Approximate-location
    /// permission has no fine position to give.
    private func wantsPrecise(near raw: CLLocationCoordinate2D) -> Bool {
        location.hasFullAccuracy && others.contains {
            !$0.isExpired && Geo.distance(from: raw, to: $0.coordinate) < Geo.nearbyRange
        }
    }

    /// The compass is always one to one: the person I picked, else the one I
    /// picked last time in this group, else the first one on the air. Someone
    /// else looking my way never takes the compass over; they get a banner.
    var focusedMember: Member? {
        let all = members
        let saved = isDemoMode ? nil
            : (defaults.dictionary(forKey: Self.focusedSlotsKey) as? [String: Int])?[groupCode]
        for slot in [focusedSlot, saved].compactMap({ $0 }) {
            if let pinned = all.first(where: { $0.slot == slot }) { return pinned }
        }
        return all.first(where: { !$0.snapshot.isExpired }) ?? all.first
    }

    /// Someone in this group, other than the person on the compass, turned
    /// my way right now.
    var lookerHere: Member? {
        guard let focused = focusedMember else { return nil }
        return members.first { $0.slot != focused.slot && $0.isFacingMe && !$0.snapshot.isStale }
    }

    static let appStoreLink = "https://apps.apple.com/app/id6808478977"

    /// 앱 없이 열리는 초대 링크 — 받은 사람은 앱 클립에서 내 쪽 화살표를 본다 (→ ClipInvite.swift).
    var clipInvite: ClipInvite? {
        isDemoGroup ? nil : ClipInvite(code: groupCode, slot: mySlot, name: displayName)
    }

    /// 초대 링크로 왔는데 Pro 가 있어야 들어갈 수 있는 코드 — 그룹 탭이 이어받는다.
    var invitedCode: String?

    /// 초대 링크(앱이 깔려 있을 때) · 앱 클립이 넘긴 초대: 그 그룹으로 바로 들어간다.
    /// 다른 그룹에 이미 있고 Pro 가 없으면 그룹 탭에서 마저 하도록 남겨 둔다.
    func open(_ invite: ClipInvite, hasPro: Bool) async {
        if memberships.contains(where: { $0.code == invite.code }) || !needsProForAnotherGroup || hasPro {
            await joinGroup(code: invite.code)
        } else {
            invitedCode = invite.code
        }
    }

    var shareMessage: String {
        String(localized: """
        서로나침반에서 우리 서로 마주봐요.
        앱에서 이 코드를 입력해 주세요: \(formattedGroupCode)
        """) + "\n" + Self.appStoreLink
    }

    // MARK: - Lifecycle

    func start() {
        startLocation()
        push.clearBadge()
        if let tap = push.openedMeetup { handleOpenedMeetup(tap) }
        // A tap that cold-launched the app arrives before this model exists, so
        // the invitation waits in the buffer until there is somebody to act on it.
        if let poke = push.openedPoke { handleOpenedPoke(poke) }
        Task { await push.refreshAuthorizationStatus() }
        if autoDemoPending {
            autoDemoPending = false
            Task { await runAutoDemo() }
        }
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                let interval = self?.pollInterval ?? 6
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func pause() {
        loop?.cancel()
        loop = nil
        location.stop()
        ledger.save()
    }

    // MARK: - Location terms

    /// The consent screen should be up.
    var asksConsent = false

    /// My position may leave this phone: the switch is on and the terms are
    /// agreed to. The demo sends nothing anywhere, so it needs no consent.
    var maySendLocation: Bool { isSharing && (isDemoMode || ledger.hasConsent) }

    private func startLocation() {
        location.mayStart = ledger.hasConsent
        guard ledger.hasConsent else {
            if isDemoMode { location.startHeadingOnly() }
            return
        }
        location.requestAuthorization()
        location.start()
    }

    /// The one way to turn sharing on: without consent it asks for that first.
    func setSharing(_ on: Bool) {
        if on, !isDemoMode, !ledger.hasConsent {
            asksConsent = true
        } else {
            isSharing = on
        }
    }

    func agreeToLocationTerms() {
        ledger.agree()
        asksConsent = false
        SharedStore.isSharing = isSharing
        startLocation()
        Task {
            if isSharing { await refreshNow() } else { isSharing = true }
            await offerPokes()
        }
    }

    /// Not now: the app still opens, with sharing off.
    func postponeLocationTerms() {
        asksConsent = false
        if isDemoMode { return }
        isSharing = false
        Task { await offerPokes() }
    }

    /// Takes the agreement back: sharing stops, my position leaves every group,
    /// and the record of whom it went to is deleted here and on the server.
    func withdrawLocationConsent() async {
        location.stop()
        location.mayStart = false
        let gone = ledger.withdraw()
        if isSharing { isSharing = false } else { await holdSeatsEverywhere() }
        try? await cloudKit.deleteProvisions(gone.map(\.id), memberID: memberID)
    }

    /// Writes down that a group just received my position.
    private func noteProvision(to groupCode: String, others: [KnownMember]) {
        guard !isDemoMode else { return }
        ledger.note(groupCode: groupCode, to: others.map { .init(memberID: $0.memberID, name: $0.name) })
    }

    /// Copies the record to the server and drops what is past its six months.
    private func settleProvisions() async {
        guard !isDemoMode, ledger.hasConsent, !isSettling else { return }
        isSettling = true
        defer { isSettling = false }
        for entry in ledger.log.unsaved() {
            do {
                try await cloudKit.saveProvision(entry, memberID: memberID)
                ledger.markSaved(entry)
            } catch {
                // It stays on this phone and goes up on a later look.
                nextSettleAt = Date().addingTimeInterval(600)
                break
            }
        }
        let old = ledger.log.expired()
        if !old.isEmpty, (try? await cloudKit.deleteProvisions(old.map(\.id), memberID: memberID)) != nil {
            ledger.remove(old)
        }
    }
    private var isSettling = false
    private var nextSettleAt = Date.distantPast

    /// Seats whose old position this phone has already tried to clear.
    private var clearedSeats: Set<String> = []

    private func clearOldLocations(in state: GroupState, code: String) async {
        guard !isDemoMode else { return }
        for claim in state.claims where claim.hasLocation && !claim.holdsSeat && claim.memberID != memberID {
            guard clearedSeats.insert("\(code)-\(claim.slot)").inserted else { continue }
            try? await service.clearOldLocation(groupCode: code, slot: claim.slot)
        }
    }

    // MARK: - 만나기 약속

    /// The promise screen to open, from a notification or a banner.
    var openedMeetup: MeetupBook.Pair?
    /// It is time to meet but sharing is off: whom to ask about.
    var asksSharingToMeet: String?

    /// Everyone I could make a promise with, in every group.
    private var meetupPairs: [MeetupBook.Pair] {
        func pairs(_ code: String, _ slot: Int, _ known: [KnownMember]) -> [MeetupBook.Pair] {
            known.map { MeetupBook.Pair(groupCode: code, mySlot: slot,
                                        partner: .init(memberID: $0.memberID, name: $0.name, slot: $0.slot)) }
        }
        if isDemoMode { return pairs(groupCode, mySlot, knownMembers) }
        return memberships.flatMap { membership in
            pairs(membership.code, membership.slot,
                  membership.code == groupCode ? knownMembers : Self.loadKnownMembers(membership.code, defaults))
        }
    }

    /// The people of the group on screen.
    var meetupPairsHere: [MeetupBook.Pair] { meetupPairs.filter { $0.groupCode == groupCode } }

    /// Asking or answering is the moment the notification question makes sense.
    func allowMeetupAlarms() async {
        guard !isScripted, push.authorizationStatus == .notDetermined else { return }
        await enablePokes()
    }

    private func handleOpenedMeetup(_ tap: PushService.MeetupTap) {
        push.openedMeetup = nil
        guard let membership = memberships.first(where: { $0.code == tap.groupCode.uppercased() }) else { return }
        Task {
            if membership.code != groupCode || isDemoMode { await switchGroup(to: membership.code) }
            await meetups.refresh()
            guard let pair = meetupPairsHere.first(where: { $0.partner.memberID == tap.partnerID }) else { return }
            if tap.isTime { goMeet(pair) } else { openedMeetup = pair }
        }
    }

    /// Time to meet: the compass, on them.
    func goMeet(_ pair: MeetupBook.Pair) {
        Task {
            if pair.groupCode != groupCode { await switchGroup(to: pair.groupCode) }
            showCompass(slot: pair.partner.slot)
            if !maySendLocation {
                asksSharingToMeet = pair.partner.name.isEmpty ? String(localized: "친구") : pair.partner.name
            }
            await refreshNow()
        }
    }

    /// Fast while somebody is turned towards somebody — that is when a second
    /// of delay is felt — and relaxed otherwise.
    var pollInterval: TimeInterval {
        if facingMemberID != nil || others.contains(where: { $0.isFacing(memberID) }) { return 2 }
        return 6
    }

    // MARK: - Asking someone to leave

    /// Every record in the group on screen at the last fetch, mine included.
    private(set) var groupBeacons: [BeaconSnapshot] = []
    /// Set when the owner asked me to leave; the app says so once.
    var kickedNotice: String?

    // MARK: - Old builds in the group

    /// Names of people in the group on screen who are on the air with a build
    /// up to 2026.50.9. Those builds treat a seat as free while its sitter has
    /// sharing off, so names can swap on their screens and on others'.
    private(set) var oldBuildMembers: [String] = []
    /// The group's title, shown once per group when an old build first turns up.
    var oldBuildNotice: String?
    /// The group's title, when someone took my seat and I moved to a free one.
    var seatMovedNotice: String?

    var oldBuildNames: String { oldBuildMembers.formatted(.list(type: .and)) }

    var updateRequestMessage: String {
        String(localized: "서로나침반을 최신 버전으로 업데이트해 주세요. 그래야 그룹에서 멤버 이름이 서로 바뀌어 보이지 않아요.")
            + "\n" + Self.appStoreLink
    }

    private static let oldBuildWarnedKey = "oldBuildWarnedGroups"

    private func noteOldBuilds(in present: [BeaconSnapshot], code: String) {
        // Until a save of mine has carried the field, a missing one proves nothing.
        guard !isDemoMode, service.recordsAppBuild else { return }
        let names = present
            .filter { $0.appBuild == nil && !$0.isExpired }
            .map { $0.displayName.isEmpty ? String(localized: "친구") : $0.displayName }
        if names != oldBuildMembers { oldBuildMembers = names }
        guard !names.isEmpty else { return }
        var warned = Set(defaults.stringArray(forKey: Self.oldBuildWarnedKey) ?? [])
        guard !warned.contains(code) else { return }
        warned.insert(code)
        defaults.set(Array(warned), forKey: Self.oldBuildWarnedKey)
        oldBuildNotice = currentMembership?.title ?? formattedGroupCode
    }
    private var cachedAccount: String??

    private func myAccount() async -> String? {
        if let cachedAccount { return cachedAccount }
        let account = await service.accountName()
        if !isDemoMode { cachedAccount = .some(account) }
        return account
    }

    /// The front seat on the air (`GroupKick`).
    var ownerSlot: Int { GroupKick.ownerSlot(groupBeacons, mySlot: mySlot) }

    var isOwner: Bool { isInGroup && !isDemoMode && ownerSlot == mySlot }

    func isOwner(_ member: Member) -> Bool { member.slot == ownerSlot }

    /// How many times this person has already been asked to leave this group.
    func kickCount(for member: Member) -> Int {
        let entries = (currentMembership?.kicks ?? []).compactMap(GroupKick.Entry.init)
        return GroupKick.count(memberID: member.memberID, account: member.snapshot.account, in: entries)
    }

    /// The owner sends someone out. Their phone notices on its next look at the
    /// group, takes its position away, and says so.
    func kick(_ member: Member) async {
        guard isOwner, let index = memberships.firstIndex(where: { $0.code == groupCode }) else { return }
        let entry = GroupKick.Entry(memberID: member.memberID, account: member.snapshot.account, at: Date())
        memberships[index].kicks = GroupKick.adding(entry, to: memberships[index].kicks ?? [])
        others.removeAll { $0.memberID == member.memberID }
        knownMembers.removeAll { $0.memberID == member.memberID }
        if focusedSlot == member.slot { focusedSlot = nil }
        updateFacing()
        await publishIfNeeded(force: true)
        // Their seat would otherwise stay held for a week; free it now. Only
        // deleted if it is still theirs.
        try? await service.withdraw(groupCode: groupCode, slot: member.slot, memberID: member.memberID)
    }

    private func leaveAfterKick() async {
        let name = currentMembership?.title ?? formattedGroupCode
        await leaveGroup()
        kickedNotice = name
    }

    // MARK: - Signals

    /// A tap sent while facing someone, kept on my beacon until the next one.
    private var outgoingSignal: (to: String, at: Date)?
    private var signalPending = false
    private var lastSignalSeen: [String: Date] = [:]
    /// Taps close together are one burst; the other side plays what is new in it.
    private var signalBurst = (id: 0, count: 0, lastTap: Date.distantPast)
    private var lastSignalTag: [String: SignalTag.Tag] = [:]
    /// The most taps one look of theirs plays back, so a long burst stays a burst.
    static let maxSignalBurst = 12

    /// One signal that just arrived; the compass flies it in and clears it.
    struct IncomingSignal: Equatable {
        let id = UUID()
        var slot: Int
        /// Taps in this burst, at least one.
        var count = 1
    }
    var incomingSignal: IncomingSignal?

    /// Sends a tap to the person I am facing. It lands on their phone within a
    /// poll or two — while facing, both sides look every two seconds.
    func sendSignal(to member: Member) async {
        guard !isDemoMode else {
            demo.echoSignal(from: member.slot)
            return
        }
        let now = Date()
        if now.timeIntervalSince(signalBurst.lastTap) > 3 {
            signalBurst.id = Int(now.timeIntervalSince1970 * 10) % 1_000_000
            signalBurst.count = 0
        }
        signalBurst.count += 1
        signalBurst.lastTap = now
        outgoingSignal = (SignalTag.make(to: member.memberID, burst: signalBurst.id, count: signalBurst.count), now)
        signalPending = true
        await publishIfNeeded(force: true)
    }

    private func receiveSignals(from beacons: [BeaconSnapshot]) {
        for beacon in beacons {
            guard let tag = SignalTag.read(beacon.signalTo), tag.to == memberID,
                  let at = beacon.signalAt,
                  at > (lastSignalSeen[beacon.memberID] ?? .distantPast) else { continue }
            lastSignalSeen[beacon.memberID] = at
            let previous = lastSignalTag[beacon.memberID]
            lastSignalTag[beacon.memberID] = tag
            // Old taps are not replayed when the app opens.
            guard Date().timeIntervalSince(at) < 15 else { continue }
            let taps = SignalTag.newTaps(tag, after: previous)
            incomingSignal = IncomingSignal(slot: beacon.slot, count: min(taps, Self.maxSignalBurst))
        }
    }

    // MARK: - Group membership

    /// Real groups, never the demo.
    var hasGroups: Bool { !memberships.isEmpty }

    /// The first group is free; each one after it is Pro (`ProFeature.moreGroups`).
    var needsProForAnotherGroup: Bool { !memberships.isEmpty }

    var currentMembership: Membership? {
        memberships.first { $0.code == groupCode }
    }

    func createGroup() async {
        leaveDemoIfNeeded()
        let code = PairingCode.generate()
        activate(Membership(code: code, slot: 1, joinedAt: Date()))
        askConsentIfNeeded()
        // The seat goes up before any position does: until it is there, the
        // person I send the code to would be told there is no such group.
        _ = await holdSeat(in: code)
        await refreshNow()
        await offerPokes()
    }

    /// Being in a group is what the location terms are about.
    private func askConsentIfNeeded() {
        if !ledger.hasConsent { asksConsent = true }
    }

    func joinGroup(code: String) async {
        let sanitized = PairingCode.sanitize(code)
        guard PairingCode.isComplete(sanitized) else { return }
        if memberships.contains(where: { $0.code == sanitized }) {
            await switchGroup(to: sanitized)
            return
        }
        leaveDemoIfNeeded()

        syncStatus = .working
        do {
            let state = try await service.fetchGroupState(code: sanitized)
            // Nobody has ever sat there: a mistyped code, not a group to found.
            guard !state.claims.isEmpty else {
                syncStatus = .failed(String(localized: "이 코드의 그룹을 찾지 못했어요. 코드를 다시 확인해 주세요. 맞는 코드라면, 보낸 사람이 앱을 연 뒤에 다시 들어가 보세요."))
                return
            }
            let existing = state.beacons
            let account = await myAccount()
            let owner = existing.map(\.slot).min() ?? 0
            if GroupKick.isBanned(memberID: memberID, account: account,
                                  in: GroupKick.entries(in: existing, ownerSlot: owner)) {
                syncStatus = .failed(String(localized: "이 그룹에서 세 번 내보내져서 다시 들어갈 수 없어요."))
                return
            }
            let slot: Int
            if let mine = state.claims.first(where: { $0.memberID == memberID }) {
                // My own seat, sharing on or off, from an earlier visit.
                slot = mine.slot
            } else {
                // A seat is taken while its sitter holds it — sharing off or the
                // app closed included — not just while they are on the air.
                // Handing it out after fifteen quiet minutes put two people on
                // one record, and their names swapped on everyone else's phone.
                guard let free = SeatClaim.freeSlot(in: state.claims, for: memberID,
                                                    released: Self.released(in: state.beacons, mySlot: 0))
                else {
                    syncStatus = .failed(SyncError.groupFull.localizedDescription)
                    return
                }
                slot = free
            }
            activate(Membership(code: sanitized, slot: slot, joinedAt: Date()))
            askConsentIfNeeded()
            // Named before my position is, so the seat is mine either way.
            if !ledger.hasConsent { _ = await holdSeat(in: sanitized) }
            syncStatus = .ok
            await refreshNow()
            await offerPokes()
        } catch {
            report(error)
        }
    }

    /// Puts another group I am in on the compass.
    func switchGroup(to code: String) async {
        guard let membership = memberships.first(where: { $0.code == code }) else { return }
        leaveDemoIfNeeded()
        guard code != groupCode || !isInGroup else { return }
        activate(membership)
        await refreshNow()
    }

    /// Leaves the group on the compass; the next one I am in takes its place.
    func leaveGroup() async {
        if isDemoMode {
            leaveDemoIfNeeded()
            return
        }
        await meetups.callOffAll(in: groupCode)
        await withdraw(from: currentMembership?.seat)
        memberships.removeAll { $0.code == groupCode }
        defaults.removeObject(forKey: Key.knownMembers(groupCode))
        if let next = memberships.first {
            activate(next)
            await refreshNow()
        } else {
            groupCode = ""
            mySlot = 0
            resetLiveState()
        }
        await syncPokeSubscriptions()
    }

    func regenerateGroupCode() async {
        await meetups.callOffAll(in: groupCode)
        await withdraw(from: currentMembership?.seat)
        memberships.removeAll { $0.code == groupCode }
        defaults.removeObject(forKey: Key.knownMembers(groupCode))
        await createGroup()
    }

    /// Makes one group the one on screen, adding it to the list if it is new.
    private func activate(_ membership: Membership) {
        if !memberships.contains(where: { $0.code == membership.code }) {
            memberships.append(membership)
        }
        groupCode = membership.code
        mySlot = membership.slot
        resetLiveState()
    }

    /// The demo borrows the compass; real groups are left as they were and come back after it.
    private func leaveDemoIfNeeded() {
        guard isDemoMode else { return }
        isDemoMode = false
        meetups.reset()
        // The demo turned sharing on for itself.
        if !ledger.hasConsent { isSharing = false; location.stop() }
        if let first = memberships.first {
            groupCode = first.code
            mySlot = first.slot
        } else {
            groupCode = ""
            mySlot = 0
        }
        resetLiveState()
    }

    private static func loadKnownMembers(_ code: String, _ defaults: UserDefaults) -> [KnownMember] {
        defaults.data(forKey: Key.knownMembers(code))
            .flatMap { try? JSONDecoder().decode([KnownMember].self, from: $0) } ?? []
    }

    /// The single-group builds kept one list of known members. It belongs to the
    /// first group only; earlier builds also lent it to every group added later,
    /// which gave a new group the old group's people and name. Moves it home,
    /// takes it back from the others, and forgets the old key.
    private static func settleLegacyKnownMembers(_ memberships: inout [Membership], _ defaults: UserDefaults) {
        guard let data = defaults.data(forKey: Key.legacyKnownMembers) else { return }
        defer { defaults.removeObject(forKey: Key.legacyKnownMembers) }
        guard let legacy = try? JSONDecoder().decode([KnownMember].self, from: data),
              let home = memberships.first else { return }
        if defaults.data(forKey: Key.knownMembers(home.code)) == nil {
            defaults.set(data, forKey: Key.knownMembers(home.code))
        }
        let lent = Set(legacy.map(\.memberID))
        for index in memberships.indices.dropFirst() {
            let code = memberships[index].code
            // Somebody really in both groups comes back at the next look.
            let own = loadKnownMembers(code, defaults).filter { !lent.contains($0.memberID) }
            defaults.set(try? JSONEncoder().encode(own), forKey: Key.knownMembers(code))
            memberships[index].names = own.map(\.name).filter { !$0.isEmpty }
        }
    }

    /// Earlier builds could write one group's people into another: a look at
    /// the group sent before a switch landed after it. Nobody can tell which
    /// list such a person belongs in, so anyone on more than one list leaves
    /// them all; the next look at their real group brings them back. Once.
    static func settleStrayKnownMembers(_ memberships: inout [Membership], _ defaults: UserDefaults) {
        guard !defaults.bool(forKey: Key.strayMembersSettled) else { return }
        defaults.set(true, forKey: Key.strayMembersSettled)
        guard memberships.count > 1 else { return }
        let lists = memberships.map { loadKnownMembers($0.code, defaults) }
        var seen = Set<String>(), stray = Set<String>()
        for list in lists {
            for id in Set(list.map(\.memberID)) where !seen.insert(id).inserted { stray.insert(id) }
        }
        guard !stray.isEmpty else { return }
        for (index, list) in lists.enumerated() {
            let own = list.filter { !stray.contains($0.memberID) }
            defaults.set(try? JSONEncoder().encode(own), forKey: Key.knownMembers(memberships[index].code))
            memberships[index].names = own.map(\.name).filter { !$0.isEmpty }
        }
    }

    /// What I call the group on screen; empty clears it back to the names.
    var groupName: String {
        get { currentMembership?.name ?? "" }
        set {
            guard let index = memberships.firstIndex(where: { $0.code == groupCode }) else { return }
            memberships[index].name = newValue.isEmpty ? nil : String(newValue.prefix(30))
        }
    }

    // MARK: - Demo

    /// One tap: an imaginary partner far away, no network at all.
    func startDemo() {
        resetLiveState()
        isDemoMode = true
        groupCode = DemoSyncService.groupCode
        mySlot = 1
        demo.reservedSlot = 1
        resetLiveState()
        if !isSharing { isSharing = true }
        meetups.reset()
        startLocation()
        Task { await refreshNow() }
    }

    var isDemoGroup: Bool {
        isDemoMode && groupCode == DemoSyncService.groupCode
    }

    /// The demo badge in 그룹 탭. Store screenshots show it as a real group.
    var showsDemoBadge: Bool { isDemoGroup && !isScreenshotScene }

    /// Dragging the dial stands in for physically turning the phone.
    func rotateSimulatedHeading(by degrees: Double) {
        simulatedHeading = Geo.normalized(simulatedHeading + degrees)
        updateFacing()
    }

    // MARK: - Facing

    /// Decides whom I am facing from the heading, and whether it is mutual.
    /// Runs on every heading change, so the moment is felt without lag.
    func updateFacing() {
        var target: String?
        if maySendLocation, isInGroup, let member = focusedMember, !member.snapshot.isStale,
           let angle = member.needleAngle {
            let wasFacing = facingMemberID == member.memberID
            let band = (wasFacing ? facingLeave : facingEnter) + member.directionSlack
            if Geo.offAxis(angle) < band {
                target = member.memberID
            }
        }
        if target != facingMemberID {
            facingMemberID = target
            // Tell the other side straight away rather than on the next tick.
            Task { await publishIfNeeded(force: false) }
        }
        updateMutual()
    }

    private func updateMutual() {
        let mutual = facingMemberID != nil
            && focusedMember?.memberID == facingMemberID
            && focusedMember?.isFacingMe == true
        guard mutual != isMutual else { return }
        isMutual = mutual
        if mutual {
            mutualSince = Date()
            if !isScreenshotScene {
                history.record()
                facedDayCount = history.dayCount
                if let facingMemberID { meetups.noteFacing(facingMemberID, in: groupCode) }
                // 서로 마주본 순간이 이 앱의 "해냈다" — 만족도 물음(리뷰 요청)이 이것을 센다.
                LeeoEngagement.shared.registerSignificantEvent()
            }
        } else {
            mutualSince = nil
        }
    }

    /// The faced days as "2026-12-01" keys, editable by hand on the calendar.
    var facedDays: Set<String> {
        get { history.days }
        set {
            history.days = newValue
            facedDayCount = history.dayCount
        }
    }

    // MARK: - 마주보자 (invitation)

    /// How long a seat stays un-invitable after an invitation. The group code
    /// is the only secret, so this is the difference between a nudge and a
    /// doorbell prank.
    let pokeCooldown: TimeInterval = 60

    func pokeCooldownRemaining(slot: Int) -> TimeInterval {
        guard let last = lastPokeSentAt[slot] else { return 0 }
        return max(0, pokeCooldown - Date().timeIntervalSince(last))
    }

    func sendPoke(to slot: Int) async {
        guard isInGroup, pokeCooldownRemaining(slot: slot) == 0 else { return }
        // The demo answers with a notification to this very phone, so it needs
        // my own permission. A real invitation needs the recipient's.
        if isDemoMode, !isAutoDemo, push.authorizationStatus == .notDetermined {
            await push.requestAuthorization()
        }
        let poke = Poke(groupCode: groupCode,
                        fromSlot: mySlot,
                        toSlot: slot,
                        fromName: myName,
                        sentAt: Date())
        lastPokeSentAt[slot] = Date()
        do {
            try await service.sendPoke(poke)
            pokeError = nil
        } catch {
            lastPokeSentAt[slot] = nil
            if !(error is CancellationError) { pokeError = error.localizedDescription }
        }
    }

    // MARK: - 보고 있어요 (I am looking your way)

    /// When each seat was last told, so the button rests like 마주보자.
    private(set) var lastGlanceSentAt: [Int: Date] = [:]

    func glanceCooldownRemaining(slot: Int) -> TimeInterval {
        guard let last = lastGlanceSentAt[slot] else { return 0 }
        return max(0, pokeCooldown - Date().timeIntervalSince(last))
    }

    /// Facing someone already leaves "they looked your way" on their side,
    /// quietly. This is the loud version: a notification, right now, while I
    /// am turned towards them.
    func sendGlance(to slot: Int) async {
        guard isInGroup, glanceCooldownRemaining(slot: slot) == 0 else { return }
        let glance = Poke(kind: .glance,
                          groupCode: groupCode,
                          fromSlot: mySlot,
                          toSlot: slot,
                          fromName: myName,
                          sentAt: Date())
        lastGlanceSentAt[slot] = Date()
        do {
            try await service.sendPoke(glance)
            pokeError = nil
        } catch {
            lastGlanceSentAt[slot] = nil
            if !(error is CancellationError) { pokeError = error.localizedDescription }
        }
    }

    /// Somebody asked me to face them and I tapped the banner: turn sharing
    /// on, point the compass at them, and fetch at once.
    private func handleOpenedPoke(_ poke: Poke) {
        guard let membership = memberships.first(where: { $0.code.uppercased() == poke.groupCode.uppercased() })
        else { return }
        push.openedPoke = nil
        if !maySendLocation { setSharing(true) }
        Task {
            // The invitation may come from a group that is not on screen.
            if membership.code != groupCode || isDemoMode { await switchGroup(to: membership.code) }
            if GroupSlot.all.contains(poke.fromSlot) { focusedSlot = poke.fromSlot }
            await refreshNow()
        }
    }

    /// Asks for notification permission, then stands up the subscription.
    /// Never at first launch: a permission sheet before the app has explained
    /// itself is the fastest way to be refused.
    func enablePokes() async {
        await push.requestAuthorization()
        await refreshPokeSubscription()
    }

    /// Asks about notifications once, right after getting into a group — the
    /// first moment the question makes sense. Left to a button in 그룹 탭, most
    /// people never found it, and every invitation sent to them went nowhere.
    private func offerPokes() async {
        // One question at a time: the location terms first.
        guard isInGroup, !asksConsent, push.authorizationStatus == .notDetermined else { return }
        await enablePokes()
    }

    private func refreshPokeSubscription() async {
        guard hasGroups, push.isAuthorized else { return }
        await syncPokeSubscriptions()
    }

    /// One subscription per group I am in, so an invitation from any of them rings.
    private func syncPokeSubscriptions() async {
        let seats = memberships.map(\.seat)
        let key = seats.map { "\($0.groupCode)-\($0.slot)" }.joined(separator: ",")
        guard pokeSubscriptionKey != key, seats.isEmpty || push.isAuthorized else { return }
        // Its own failure is not the pokes' problem; tried again on the next launch.
        try? await cloudKit.syncMeetupSubscriptions(seats)
        do {
            try await cloudKit.syncPokeSubscriptions(seats)
            pokeSubscriptionKey = key
            pokeError = nil
        } catch where !(error is CancellationError) {
            pokeError = error.localizedDescription
        } catch {}
    }

    var canReceivePokes: Bool {
        isDemoMode ? push.isAuthorized : (push.canReceivePokes && pokeSubscriptionKey != nil)
    }

    // MARK: - Siri · Shortcuts

    /// What a widget tap asked for; the compass screen acts on it and clears it.
    var widgetLink: WidgetLink?

    /// Bumped when Siri asks to open the compass, so `RootView` switches tab.
    private(set) var compassRequest = 0

    /// Opens the compass on one member (Siri "show me where they are").
    func showCompass(slot: Int) {
        focusedSlot = slot
        compassRequest += 1
    }

    /// One fetch for Siri, which may run while the app is in the background and
    /// the polling loop is stopped. Follows the same switch as the app: with
    /// sharing off nothing is sent or fetched, so this returns false.
    func refreshForSiri() async -> Bool {
        guard isInGroup, !isDemoMode, maySendLocation else { return false }
        if location.location == nil || (location.location?.timestamp.timeIntervalSinceNow ?? -.infinity) < -120 {
            _ = await location.requestOnce()
        }
        await refreshNow()
        return true
    }

    // MARK: - Sync

    func refreshNow() async {
        await publishIfNeeded(force: true)
        await fetchGroup()
        await meetups.refreshIfDue()
        await refreshPokeSubscription()
    }

    private func tick() async {
        // Being invitable matters most exactly while sharing is off.
        await refreshPokeSubscription()
        // A promise stands whether or not sharing is on right now.
        await meetups.refreshIfDue()
        guard maySendLocation else {
            // Undecided about the terms: leave the group as it is until they answer.
            if !asksConsent { await holdSeatsIfDue() }
            return
        }
        await publishIfNeeded(force: false)
        await fetchGroup()
        await publishToOtherGroups()
        if Date() > nextSettleAt { await settleProvisions() }
    }

    /// The groups not on screen still need to know where I am, just not every
    /// few seconds: once a minute, never facing anyone, and on the same grid as
    /// the group on screen would get — fine when someone there is nearby, or
    /// they could never find my direction.
    private func publishToOtherGroups() async {
        guard !isDemoMode, let raw = myCoordinate else { return }
        for membership in memberships where membership.code != groupCode {
            if let last = backgroundPublishAt[membership.code], Date().timeIntervalSince(last) < 60 { continue }
            let state = try? await service.fetchGroupState(code: membership.code)
            let theirs = state?.beacons ?? []
            if let state { await clearOldLocations(in: state, code: membership.code) }
            let nearby = location.hasFullAccuracy && theirs.contains {
                $0.memberID != memberID && !$0.isExpired
                    && Geo.distance(from: raw, to: $0.coordinate) < Geo.nearbyRange
            }
            backgroundNearby[membership.code] = nearby
            lookersElsewhere[membership.code] = theirs.first {
                $0.memberID != memberID && $0.isFacing(memberID)
            }?.displayName
            let coordinate = Geo.blurred(raw, precise: nearby)
            let snapshot = BeaconSnapshot(groupCode: membership.code,
                                          slot: membership.slot,
                                          memberID: memberID,
                                          displayName: displayName,
                                          coordinate: coordinate,
                                          updatedAt: Date(),
                                          lastFacingMemberID: lastFacingMemberID,
                                          lastFacingAt: lastFacingAt,
                                          kicks: membership.kicks ?? [])
            do {
                try await service.publish(snapshot)
                backgroundPublishAt[membership.code] = Date()
                noteProvision(to: membership.code, others: Self.loadKnownMembers(membership.code, defaults))
            } catch SyncError.seatTaken {
                await relocate(in: membership.code)
            } catch {
                report(error)
            }
        }
    }

    private func publishIfNeeded(force: Bool) async {
        guard isInGroup, maySendLocation, let raw = myCoordinate, !isPublishing else { return }
        let precise = wantsPrecise(near: raw)
        location.isPrecise = precise || backgroundNearby.values.contains(true)
        let coordinate = Geo.blurred(raw, precise: precise)

        if !force, let lastCoordinate = lastPublishedCoordinate, let lastPublishAt {
            let moved = Geo.distance(from: lastCoordinate, to: coordinate) > 1
            let turned = lastPublishedFacing != facingMemberID || signalPending
            // A facing phone keeps its record fresh so the other side can trust it.
            let maxAge: TimeInterval = facingMemberID != nil ? 4 : 60
            let aged = Date().timeIntervalSince(lastPublishAt) > maxAge
            guard moved || turned || aged else { return }
        }

        if let facingMemberID {
            lastFacingMemberID = facingMemberID
            lastFacingAt = Date()
        }
        let snapshot = BeaconSnapshot(groupCode: groupCode,
                                      slot: mySlot,
                                      memberID: memberID,
                                      displayName: displayName,
                                      coordinate: coordinate,
                                      updatedAt: Date(),
                                      facingMemberID: facingMemberID,
                                      lastFacingMemberID: lastFacingMemberID,
                                      lastFacingAt: lastFacingAt,
                                      signalTo: outgoingSignal?.to,
                                      signalAt: outgoingSignal?.at,
                                      kicks: currentMembership?.kicks ?? [])
        isPublishing = true
        defer { isPublishing = false }
        do {
            try await service.publish(snapshot)
            if snapshot.groupCode == groupCode { noteProvision(to: groupCode, others: knownMembers) }
            lastPublishedCoordinate = coordinate
            lastPublishedFacing = snapshot.facingMemberID
            lastPublishAt = Date()
            if snapshot.signalAt == outgoingSignal?.at { signalPending = false }
            if syncStatus != .ok { syncStatus = .ok }
        } catch SyncError.seatTaken {
            // Somebody else holds this seat. Their record is left alone; I move,
            // and the next tick publishes from the new seat.
            await relocate(in: snapshot.groupCode)
        } catch {
            report(error)
        }
    }

    private func fetchGroup() async {
        guard isInGroup else { return }
        do {
            let code = groupCode
            let state = try await service.fetchGroupState(code: code)
            let all = state.beacons
            // Another group came on screen while this was in the air. Its people
            // are not this group's: writing them down mixed the two groups' names.
            guard code == groupCode else { return }
            groupBeacons = all
            let kicks = GroupKick.entries(in: all, ownerSlot: ownerSlot)
            if !isOwner, !isDemoMode {
                let account = await myAccount()
                guard code == groupCode else { return }
                if GroupKick.wasKicked(memberID: memberID, account: account,
                                       joinedAt: currentMembership?.joinedAt, by: kicks) {
                    await leaveAfterKick()
                    return
                }
            }
            // Identity is the member ID, never the seat: two phones can land on
            // the same seat, and filtering by seat would hide the other person.
            others = all
                .filter { $0.memberID != memberID && !GroupKick.isKicked($0, by: kicks) }
                .sorted { $0.slot < $1.slot }
            receiveSignals(from: others)
            noteOldBuilds(in: others, code: code)
            remember(others)
            noteLooks(all)
            await clearOldLocations(in: state, code: code)
            guard code == groupCode else { return }
            if !isDemoMode, SeatClaim.isTaken(mySlot, in: state.claims, from: memberID) {
                await relocate(in: code)
            }
            updateFacing()
            if syncStatus != .ok { syncStatus = .ok }
        } catch {
            report(error)
        }
    }

    /// Someone else holds my seat in `code` — I was away longer than a seat is
    /// kept, or a phone on an older build took it. Their record stays as it is;
    /// I take the first free seat. Identity never moves with a seat, only the
    /// colour does.
    private func relocate(in code: String) async {
        guard !isDemoMode,
              let index = memberships.firstIndex(where: { $0.code == code }),
              let state = try? await service.fetchGroupState(code: code)
        else { return }
        let current = memberships[index].slot
        // It may have come free again meanwhile; the next write will tell.
        guard SeatClaim.isTaken(current, in: state.claims, from: memberID) else { return }
        guard let free = SeatClaim.freeSlot(in: state.claims, for: memberID,
                                            released: Self.released(in: state.beacons, mySlot: current))
        else {
            report(SyncError.groupFull)
            return
        }
        let title = memberships[index].title
        if code == groupCode {
            mySlot = free
            lastPublishAt = nil
            lastPublishedCoordinate = nil
        } else {
            memberships[index].slot = free
            backgroundPublishAt[code] = nil
        }
        // Two people joining at the same moment is not news; losing a seat I
        // had been sitting on is.
        if let joinedAt = memberships[index].joinedAt, Date().timeIntervalSince(joinedAt) > 120 {
            seatMovedNotice = title
        }
        await syncPokeSubscriptions()
    }

    /// Members the owner sent out: their seats are free to take.
    private static func released(in beacons: [BeaconSnapshot], mySlot: Int) -> Set<String> {
        let entries = GroupKick.entries(in: beacons, ownerSlot: GroupKick.ownerSlot(beacons, mySlot: mySlot))
        return Set(beacons.filter { GroupKick.isKicked($0, by: entries) }.map(\.memberID))
    }

    /// Keeps every look my way, so the widget and the Pro history can show more
    /// than the last one. The demo's made-up partner is never written down.
    private func noteLooks(_ all: [BeaconSnapshot]) {
        guard !isDemoMode else { return }
        var history = SharedStore.looks          // the widget may have added some
        guard history.note(all, me: memberID) || history != looks else { return }
        SharedStore.looks = history
        looks = history
        reloadWidgets()
    }

    /// The widget redraws from the app group; WidgetKit rations these calls, so
    /// they are only made when something it shows has changed.
    func reloadWidgets() {
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// A request cut short — the app went to the background mid-fetch — is not
    /// a failure; the next tick simply asks again.
    private func report(_ error: Error) {
        guard !(error is CancellationError) else { return }
        syncStatus = .failed(error.localizedDescription)
    }

    private func remember(_ present: [BeaconSnapshot]) {
        var known = knownMembers
        for snapshot in present {
            known.removeAll { $0.memberID == snapshot.memberID || $0.slot == snapshot.slot }
            known.append(KnownMember(memberID: snapshot.memberID,
                                     slot: snapshot.slot,
                                     name: snapshot.displayName))
        }
        known.sort { $0.slot < $1.slot }
        if known != knownMembers { knownMembers = known }

        let names = known.map(\.name).filter { !$0.isEmpty }
        if let index = memberships.firstIndex(where: { $0.code == groupCode }),
           memberships[index].names != names {
            memberships[index].names = names
        }
    }

    private func withdraw(from seat: Seat?) async {
        guard let seat, !isDemoMode else { return }
        do {
            try await service.withdraw(groupCode: seat.groupCode, slot: seat.slot, memberID: memberID)
            if seat.groupCode == groupCode {
                lastPublishAt = nil
                lastPublishedCoordinate = nil
            }
            backgroundPublishAt[seat.groupCode] = nil
        } catch {
            report(error)
        }
    }

    /// Sharing off: my position leaves every group, not just the one on screen —
    /// but my seats stay mine. Deleting the record used to make the seat look
    /// free, the next person to join sat on it, and from then on two people
    /// shared one record and one name.
    private func holdSeatsEverywhere() async {
        if isDemoMode { return }
        for membership in memberships {
            if await holdSeat(in: membership.code) == false {
                // Lost it while away: hold the new one instead.
                await relocate(in: membership.code)
                _ = await holdSeat(in: membership.code)
            }
        }
        seatsHeldAt = Date()
        lastPublishAt = nil
        lastPublishedCoordinate = nil
        backgroundPublishAt = [:]
    }

    /// Writes a position-free record on my seat in `code`. False if someone
    /// else holds the seat.
    private func holdSeat(in code: String) async -> Bool {
        guard let membership = memberships.first(where: { $0.code == code }) else { return true }
        let hold = BeaconSnapshot.seatHold(groupCode: code, slot: membership.slot,
                                           memberID: memberID, displayName: displayName,
                                           kicks: membership.kicks ?? [])
        do {
            try await service.publish(hold)
            return true
        } catch SyncError.seatTaken {
            return false
        } catch {
            report(error)
            return true
        }
    }

    /// When my seats were last held with sharing off. Refreshed now and then
    /// while the app is open, so a week of sharing off does not lose them.
    private var seatsHeldAt: Date?

    private func holdSeatsIfDue() async {
        guard hasGroups, !isDemoMode else { return }
        if let seatsHeldAt, Date().timeIntervalSince(seatsHeldAt) < 6 * 60 * 60 { return }
        await holdSeatsEverywhere()
    }

    private func resetLiveState() {
        others = []
        knownMembers = isDemoMode ? [] : Self.loadKnownMembers(groupCode, defaults)
        focusedSlot = nil
        facingMemberID = nil
        isMutual = false
        mutualSince = nil
        lastPokeSentAt = [:]
        lastGlanceSentAt = [:]
        groupBeacons = []
        oldBuildMembers = []
        outgoingSignal = nil
        signalPending = false
        lastSignalSeen = [:]
        lastSignalTag = [:]
        lastPublishAt = nil
        lastPublishedCoordinate = nil
        lastPublishedFacing = nil
        demo.reservedSlot = max(mySlot, 1)
        syncStatus = .idle
    }
}
