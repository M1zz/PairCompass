import CloudKit
import Foundation

/// Stores each beacon in the *public* database under a record name derived from
/// the group code and the seat number. That means:
///   - no query indexes to configure (a whole group is four recordID fetches)
///   - no user accounts, no friend graph, no server of my own
///   - anyone who knows the code can read that group, so codes are secrets
@MainActor
final class CloudKitSyncService: BeaconSyncService {

    private let database: CKDatabase

    init(container: CKContainer = .default()) {
        self.database = container.publicCloudDatabase
    }

    private func recordID(groupCode: String, slot: Int) -> CKRecord.ID {
        CKRecord.ID(recordName: BeaconSnapshot.recordName(groupCode: groupCode, slot: slot))
    }

    func publish(_ snapshot: BeaconSnapshot) async throws {
        let record = CKRecord(recordType: BeaconSnapshot.recordType,
                              recordID: recordID(groupCode: snapshot.groupCode, slot: snapshot.slot))
        snapshot.apply(to: record)
        do {
            // .allKeys + a freshly built record means "last writer wins",
            // which is exactly right: only my device ever writes my seat.
            _ = try await database.modifyRecords(saving: [record],
                                                 deleting: [],
                                                 savePolicy: .allKeys,
                                                 atomically: true)
        } catch {
            throw Self.translate(error)
        }
    }

    func fetchGroup(code: String) async throws -> [BeaconSnapshot] {
        let ids = GroupSlot.all.map { recordID(groupCode: code, slot: $0) }
        do {
            let results = try await database.records(for: ids)
            return results.values.compactMap { result in
                // An empty seat comes back as .unknownItem, which is not an error here.
                guard let record = try? result.get() else { return nil }
                return BeaconSnapshot(record: record)
            }
            .sorted { $0.slot < $1.slot }
        } catch {
            throw Self.translate(error)
        }
    }

    func withdraw(groupCode: String, slot: Int) async throws {
        do {
            _ = try await database.deleteRecord(withID: recordID(groupCode: groupCode, slot: slot))
        } catch let error as CKError where error.code == .unknownItem {
            return
        } catch {
            throw Self.translate(error)
        }
    }

    nonisolated private static func translate(_ error: Error) -> Error {
        guard let ckError = error as? CKError else {
            return SyncError.underlying(error.localizedDescription)
        }
        switch ckError.code {
        case .notAuthenticated:
            return SyncError.notSignedIntoiCloud
        case .networkUnavailable, .networkFailure, .serviceUnavailable:
            return SyncError.networkUnavailable
        case .badContainer, .missingEntitlement, .badDatabase:
            return SyncError.cloudKitNotConfigured
        default:
            return SyncError.underlying(ckError.localizedDescription)
        }
    }
}
