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

    /// Nudge one member so their phone buzzes even with the app closed.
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
            return "iCloud에 로그인되어 있지 않습니다. 설정 앱에서 로그인해 주세요."
        case .networkUnavailable:
            return "네트워크에 연결할 수 없습니다."
        case .cloudKitNotConfigured:
            return "CloudKit이 아직 설정되지 않았습니다. 데모 모드로 먼저 확인해 보세요."
        case .groupFull:
            return "이 그룹은 이미 4명이 모두 찼습니다."
        case .notificationsDenied:
            return "알림이 꺼져 있어 콕 찌르기를 받을 수 없습니다. 설정 앱에서 알림을 켜 주세요."
        case .underlying(let message):
            return message
        }
    }
}
