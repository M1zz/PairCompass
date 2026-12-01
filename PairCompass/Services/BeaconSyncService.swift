import Foundation

/// The transport that carries beacons between the phones in a group.
/// Swapping CloudKit for a custom backend later means writing one more conformance.
@MainActor
protocol BeaconSyncService: AnyObject {
    /// Upload (or overwrite) my own beacon.
    func publish(_ snapshot: BeaconSnapshot) async throws
    /// Read every occupied seat in the group, mine included.
    func fetchGroup(code: String) async throws -> [BeaconSnapshot]
    /// Give up my seat when I stop sharing or leave the group.
    func withdraw(groupCode: String, slot: Int) async throws

    /// Ask one member to face me, so their phone buzzes even with the app closed.
    func sendPoke(_ poke: Poke) async throws

    /// Stand up a push subscription for pokes addressed to my seat.
    /// Idempotent: calling it again with the same group and seat changes nothing.
    func subscribeToPokes(groupCode: String, slot: Int) async throws

    /// Tear down whatever `subscribeToPokes` last created. Called on leaving a
    /// group, so a stale group's pokes cannot keep arriving.
    func unsubscribeFromPokes() async throws
}

enum SyncError: LocalizedError {
    case notSignedIntoiCloud
    case networkUnavailable
    case cloudKitNotConfigured
    case groupFull
    case notificationsDenied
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
        case .underlying(let message):
            return message
        }
    }
}
