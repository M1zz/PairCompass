import Foundation

/// The transport that carries beacons between the phones in a group.
/// Swapping CloudKit for a custom backend later means writing one more conformance.
@MainActor
protocol BeaconSyncService: AnyObject {
    /// Upload my own beacon, or a seat hold (`BeaconSnapshot.seatHold`).
    /// Throws `SyncError.seatTaken`, writing nothing, when someone else holds
    /// the seat: their record is never written over.
    func publish(_ snapshot: BeaconSnapshot) async throws
    /// Read the group: who is on the air, and who holds which seat.
    func fetchGroupState(code: String) async throws -> GroupState
    /// Give up my seat when I leave the group. Deletes the record only if it is
    /// `memberID`'s.
    func withdraw(groupCode: String, slot: Int, memberID: String) async throws

    /// Ask one member to face me, so their phone buzzes even with the app closed.
    func sendPoke(_ poke: Poke) async throws

    /// Makes the push subscriptions match exactly these seats — one per group I
    /// am in — creating the missing and deleting the rest, so a group I left
    /// cannot keep buzzing this phone. An empty list removes them all.
    func syncPokeSubscriptions(_ seats: [Seat]) async throws

    /// True once a save has gone through with `appBuild` in it — the server
    /// knows the field, so a record without it really is from an old build.
    var recordsAppBuild: Bool { get }

    /// This phone's iCloud account as CloudKit names it, so a kick can follow
    /// the person across reinstalls. Nil when unknown.
    func accountName() async -> String?

    /// Takes the position off a seat whose sitter has been gone longer than a
    /// seat is held. The seat itself, and the name on it, stay as they are.
    func clearOldLocation(groupCode: String, slot: Int) async throws

    /// Keeps a copy of one day's provision record (`ProvisionEntry`).
    func saveProvision(_ entry: ProvisionEntry, memberID: String) async throws
    func deleteProvisions(_ entryIDs: [String], memberID: String) async throws

    /// 만나기 약속, by record name. Missing ones are simply not returned.
    func fetchMeetups(ids: [String]) async throws -> [Meetup]
    /// Throws `SyncError.meetupChanged`, writing nothing, when the other side
    /// changed it since it was last read.
    func saveMeetup(_ meetup: Meetup) async throws
    /// Like `syncPokeSubscriptions`, for promises.
    func syncMeetupSubscriptions(_ seats: [Seat]) async throws
}

/// What a stand-in without a server has no use for.
extension BeaconSyncService {
    func clearOldLocation(groupCode: String, slot: Int) async throws {}
    func saveProvision(_ entry: ProvisionEntry, memberID: String) async throws {}
    func deleteProvisions(_ entryIDs: [String], memberID: String) async throws {}
    func fetchMeetups(ids: [String]) async throws -> [Meetup] { [] }
    func saveMeetup(_ meetup: Meetup) async throws {}
    func syncMeetupSubscriptions(_ seats: [Seat]) async throws {}
}

extension BeaconSyncService {
    /// Everyone on the air, mine included.
    func fetchGroup(code: String) async throws -> [BeaconSnapshot] {
        try await fetchGroupState(code: code).beacons
    }
}

/// One group I am in, and my seat there.
struct Seat: Codable, Hashable {
    var groupCode: String
    var slot: Int
}

enum SyncError: LocalizedError {
    case notSignedIntoiCloud
    case networkUnavailable
    case cloudKitNotConfigured
    case groupFull
    case notificationsDenied
    /// Someone else holds the seat I tried to write. Never shown: the app
    /// moves to a free seat instead.
    case seatTaken
    /// The promise changed on the other phone a moment before mine.
    case meetupChanged
    case underlying(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIntoiCloud:
            return String(localized: "iCloud에 로그인되어 있지 않아요. 설정 앱에서 로그인해 주세요.")
        case .networkUnavailable:
            return String(localized: "인터넷에 연결할 수 없어요.")
        case .cloudKitNotConfigured:
            return String(localized: "지금은 서버에 연결할 수 없어요. 잠시 뒤 다시 시도해 주세요.")
        case .groupFull:
            return String(localized: "이 그룹은 이미 4명이 모두 찼어요.")
        case .notificationsDenied:
            return String(localized: "알림이 꺼져 있어요. 설정 앱에서 서로나침반 알림을 켜 주세요.")
        case .seatTaken:
            return nil
        case .meetupChanged:
            return String(localized: "그 사이 상대가 약속을 바꿨어요. 다시 확인해 주세요.")
        case .underlying(let message):
            return message
        }
    }
}
