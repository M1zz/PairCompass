import Foundation
import Observation
import UserNotifications

/// Every live 만나기 약속 I am part of, in any of my groups.
@MainActor
@Observable
final class MeetupBook {

    /// Someone I could make a promise with, in one group.
    struct Pair: Equatable, Identifiable {
        var groupCode: String
        /// My seat in that group.
        var mySlot: Int
        var partner: Meetup.Person
        var id: String { "\(groupCode)-\(partner.memberID)" }
    }

    private(set) var all: [Meetup] = []
    private(set) var error: String?
    private(set) var isSending = false

    @ObservationIgnored private let service: () -> BeaconSyncService
    @ObservationIgnored private let pairs: () -> [Pair]
    @ObservationIgnored private let me: () -> (memberID: String, name: String)
    @ObservationIgnored private let isDemo: () -> Bool
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var refreshedAt = Date.distantPast
    /// Kept promises, as `id@time`.
    private var kept: Set<String>

    private enum Key {
        static let all = "meetups"
        static let kept = "meetupsKept"
    }

    init(defaults: UserDefaults,
         service: @escaping () -> BeaconSyncService,
         pairs: @escaping () -> [Pair],
         me: @escaping () -> (memberID: String, name: String),
         isDemo: @escaping () -> Bool) {
        self.defaults = defaults
        self.service = service
        self.pairs = pairs
        self.me = me
        self.isDemo = isDemo
        kept = Set(defaults.stringArray(forKey: Key.kept) ?? [])
        all = Self.stored(defaults)
    }

    // MARK: - Reading

    /// Soonest first.
    func live(at now: Date = Date()) -> [Meetup] {
        all.filter { $0.isLive(at: now) }.sorted { $0.meetAt < $1.meetAt }
    }

    func current(with memberID: String, in groupCode: String, at now: Date = Date()) -> Meetup? {
        let id = Meetup.recordName(groupCode: groupCode, me().memberID, memberID)
        return all.first { $0.id == id && $0.isLive(at: now) }
    }

    /// The next one somebody is waiting for my answer on.
    func asked(at now: Date = Date()) -> Meetup? {
        live(at: now).first { $0.awaitsAnswer(from: me().memberID) }
    }

    func happening(at now: Date = Date()) -> Meetup? {
        live(at: now).first { $0.isTime(at: now) && !isKept($0) }
    }

    func isKept(_ meetup: Meetup) -> Bool { kept.contains(Self.keptKey(meetup)) }

    func pair(for meetup: Meetup) -> Pair {
        let partner = meetup.partner(of: me().memberID)
        return pairs().first { $0.groupCode == meetup.groupCode && $0.partner.memberID == partner.memberID }
            ?? Pair(groupCode: meetup.groupCode,
                    mySlot: meetup.from.memberID == me().memberID ? meetup.from.slot : meetup.to.slot,
                    partner: partner)
    }

    // MARK: - Fetching

    func refreshIfDue() async {
        // Waiting for an answer is worth looking at more often.
        let wait: TimeInterval = isDemo() ? 3 : (live().contains { $0.state == .pending } ? 15 : 60)
        guard Date().timeIntervalSince(refreshedAt) > wait else { return }
        await refresh()
    }

    func refresh() async {
        refreshedAt = Date()
        let wasDemo = isDemo()
        let mine = me().memberID
        let ids = pairs().map { Meetup.recordName(groupCode: $0.groupCode, mine, $0.partner.memberID) }
        guard !ids.isEmpty else { return set([]) }
        // Offline keeps what is already here: the promise still stands.
        guard let found = try? await service().fetchMeetups(ids: ids), wasDemo == isDemo() else { return }
        set(found)
    }

    /// The demo came or went: its promises are not mine.
    func reset() {
        all = isDemo() ? [] : Self.stored(defaults)
        error = nil
        refreshedAt = .distantPast
    }

    // MARK: - Changing

    @discardableResult
    func propose(to pair: Pair, at date: Date, now: Date = Date()) async -> Bool {
        guard date >= Meetup.earliest(after: now), current(with: pair.partner.memberID, in: pair.groupCode) == nil
        else { return false }
        let me = me()
        return await send(Meetup(groupCode: pair.groupCode,
                                 from: .init(memberID: me.memberID, name: me.name, slot: pair.mySlot),
                                 to: pair.partner, meetAt: date,
                                 changedBy: me.memberID, changedAt: now))
    }

    @discardableResult
    func accept(_ meetup: Meetup) async -> Bool { await send(meetup.accepted(by: me().memberID)) }

    /// 어려워요 and 약속 취소 are the same thing to the other side.
    @discardableResult
    func callOff(_ meetup: Meetup) async -> Bool { await send(meetup.calledOff(by: me().memberID)) }

    @discardableResult
    func remind(_ meetup: Meetup) async -> Bool { await send(meetup.reminded(by: me().memberID)) }

    /// I am leaving the group: nobody should be left waiting for me.
    func callOffAll(in groupCode: String) async {
        for meetup in live() where meetup.groupCode == groupCode { await callOff(meetup) }
        set(all.filter { $0.groupCode != groupCode })
    }

    /// We faced each other. If that was the promise, it is kept.
    func noteFacing(_ memberID: String, in groupCode: String, at now: Date = Date()) {
        guard let meetup = current(with: memberID, in: groupCode, at: now), meetup.isTime(at: now) else { return }
        kept.insert(Self.keptKey(meetup))
        if !isDemo() { defaults.set(Array(kept.sorted().suffix(50)), forKey: Key.kept) }
    }

    private func send(_ changed: Meetup?) async -> Bool {
        guard var changed, !isSending else { return false }
        isSending = true
        defer { isSending = false }
        // Seats can have moved since the promise was made; pushes go to seats.
        let pair = pair(for: changed)
        let isMine = changed.from.memberID == me().memberID
        changed.from.slot = isMine ? pair.mySlot : pair.partner.slot
        changed.to.slot = isMine ? pair.partner.slot : pair.mySlot
        do {
            try await service().saveMeetup(changed)
            set(all.filter { $0.id != changed.id } + [changed])
            error = nil
            return true
        } catch {
            if !(error is CancellationError) { self.error = error.localizedDescription }
            // They may have answered or changed it at the same moment.
            await refresh()
            return false
        }
    }

    private func set(_ meetups: [Meetup]) {
        let next = meetups.filter { $0.isLive() }.sorted { $0.meetAt < $1.meetAt }
        if next != all { all = next }
        guard !isDemo() else { return }
        defaults.set(try? JSONEncoder().encode(next), forKey: Key.all)
        let mine = me().memberID
        Task { await MeetupAlarm.sync(next, me: mine) }
    }

    private static func stored(_ defaults: UserDefaults) -> [Meetup] {
        defaults.data(forKey: Key.all).flatMap { try? JSONDecoder().decode([Meetup].self, from: $0) } ?? []
    }

    private static func keptKey(_ meetup: Meetup) -> String {
        "\(meetup.id)@\(Int(meetup.meetAt.timeIntervalSince1970))"
    }
}

/// Rings this phone ten minutes before an agreed promise and at its time.
/// Unanswered ones never ring.
enum MeetupAlarm {
    static let category = "MEETUP_TIME"
    private static let prefix = "meetup.time."

    struct Ring: Equatable {
        var id: String
        var at: Date
        var title: String
        var meetup: Meetup
    }

    static func rings(for meetups: [Meetup], me: String, now: Date = Date()) -> [Ring] {
        meetups.filter { $0.state == .agreed }.flatMap { meetup -> [Ring] in
            let raw = meetup.partner(of: me).name
            let name = raw.isEmpty ? String(localized: "친구") : raw
            return [
                Ring(id: prefix + "early." + meetup.id, at: meetup.meetAt.addingTimeInterval(-Meetup.early),
                     title: String(localized: "10분 뒤에 \(name)님과 만나요"), meetup: meetup),
                Ring(id: prefix + "now." + meetup.id, at: meetup.meetAt,
                     title: String(localized: "\(name)님과 만날 시간이에요"), meetup: meetup),
            ]
        }
        .filter { $0.at > now }
    }

    static func sync(_ meetups: [Meetup], me: String) async {
        let center = UNUserNotificationCenter.current()
        let wanted = rings(for: meetups, me: me)
        let ids = Set(wanted.map(\.id))
        let stale = await center.pendingNotificationRequests().map(\.identifier)
            .filter { $0.hasPrefix(prefix) && !ids.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        for ring in wanted {
            let content = UNMutableNotificationContent()
            content.title = ring.title
            content.body = String(localized: "앱을 열고 서로 마주봐요.")
            content.sound = .default
            content.categoryIdentifier = category
            content.userInfo = ["groupCode": ring.meetup.groupCode,
                                "changedBy": ring.meetup.partner(of: me).memberID]
            let wait = max(ring.at.timeIntervalSinceNow, 1)
            try? await center.add(UNNotificationRequest(
                identifier: ring.id, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
        }
    }
}
