import CloudKit
import Foundation

/// Stores each beacon in the *public* database under a record name derived from
/// the group code and the seat number. That means:
///   - no query indexes to configure (a whole group is four recordID fetches)
///   - no user accounts, no friend graph, no server of my own
///   - anyone who knows the code can read that group, so codes are secrets
@MainActor
final class CloudKitSyncService: BeaconSyncService {

    private let injectedContainer: CKContainer?
    private var cachedDatabase: CKDatabase?

    /// Names the container outright instead of asking for `CKContainer.default()`.
    ///
    /// The default container reads the iCloud entitlement and raises an
    /// Objective-C exception — not a catchable Swift error — when there is none,
    /// which killed the app at launch on any build that had not had a Team set
    /// yet. An explicit identifier always constructs; if the app turns out not
    /// to be entitled to it, the requests fail with `.missingEntitlement`,
    /// which `translate` already turns into "CloudKit이 아직 설정되지 않았습니다".
    /// That is the difference between a crash and a sentence the user can act on.
    ///
    /// Building the container can hold the main thread long enough for the launch
    /// watchdog to kill the app, so it is built off the main thread on first use.
    init(container: CKContainer? = nil) {
        injectedContainer = container
    }

    private func database() async -> CKDatabase {
        if let cachedDatabase { return cachedDatabase }
        let container: CKContainer
        if let injectedContainer {
            container = injectedContainer
        } else {
            let identifier = Self.defaultContainerIdentifier
            container = await Task.detached { CKContainer(identifier: identifier) }.value
        }
        let database = container.publicCloudDatabase
        cachedDatabase = database
        return database
    }

    /// Matches `iCloud.$(PRODUCT_BUNDLE_IDENTIFIER)` in the entitlements file.
    static var defaultContainerIdentifier: String {
        "iCloud." + (Bundle.main.bundleIdentifier ?? "com.example.PairCompass")
    }

    private func recordID(groupCode: String, slot: Int) -> CKRecord.ID {
        CKRecord.ID(recordName: BeaconSnapshot.recordName(groupCode: groupCode, slot: slot))
    }

    func publish(_ snapshot: BeaconSnapshot) async throws {
        let record = CKRecord(recordType: BeaconSnapshot.recordType,
                              recordID: recordID(groupCode: snapshot.groupCode, slot: snapshot.slot))
        snapshot.apply(to: record)
        if schemaLacksFacingTrail {
            BeaconSnapshot.facingTrailKeys.forEach { record[$0] = nil }
        }
        do {
            try await save(record)
        } catch let error as CKError where !schemaLacksFacingTrail && Self.isSchemaRejection(error) {
            // The "last looked your way" fields are newer than the production
            // schema until it is deployed. Losing that one line is fine;
            // losing the whole beacon is not.
            schemaLacksFacingTrail = true
            BeaconSnapshot.facingTrailKeys.forEach { record[$0] = nil }
            do { try await save(record) } catch { throw Self.translate(error) }
        } catch {
            throw Self.translate(error)
        }
    }

    private var schemaLacksFacingTrail = false

    private func save(_ record: CKRecord) async throws {
        // .allKeys + a freshly built record means "last writer wins",
        // which is exactly right: only my device ever writes my seat.
        let results = try await database().modifyRecords(saving: [record],
                                                       deleting: [],
                                                       savePolicy: .allKeys,
                                                       atomically: true)
        if case .failure(let error) = results.saveResults[record.recordID] { throw error }
    }

    private static func isSchemaRejection(_ error: CKError) -> Bool {
        switch error.code {
        case .invalidArguments, .serverRejectedRequest, .unknownItem:
            return true
        case .partialFailure:
            return error.partialErrorsByItemID?.values.contains {
                ($0 as? CKError).map(isSchemaRejection) ?? false
            } ?? false
        default:
            return false
        }
    }

    func fetchGroup(code: String) async throws -> [BeaconSnapshot] {
        let ids = GroupSlot.all.map { recordID(groupCode: code, slot: $0) }
        do {
            let results = try await database().records(for: ids)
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
            _ = try await database().deleteRecord(withID: recordID(groupCode: groupCode, slot: slot))
        } catch let error as CKError where error.code == .unknownItem {
            return
        } catch {
            throw Self.translate(error)
        }
    }

    // MARK: - Pokes

    /// The same record is reused for every poke in one direction, so this is an
    /// overwrite rather than an insert. The subscription fires on updates too,
    /// which is what makes a second poke push as loudly as the first.
    func sendPoke(_ poke: Poke) async throws {
        let id = CKRecord.ID(recordName: Poke.recordName(groupCode: poke.groupCode,
                                                         fromSlot: poke.fromSlot,
                                                         toSlot: poke.toSlot))
        let record = CKRecord(recordType: Poke.recordType, recordID: id)
        poke.apply(to: record)
        do {
            _ = try await database().modifyRecords(saving: [record],
                                                 deleting: [],
                                                 savePolicy: .allKeys,
                                                 atomically: true)
        } catch {
            throw Self.translate(error)
        }
    }

    /// A standing query subscription on the public database: "tell this device
    /// whenever a Poke record addressed to my seat in my group appears or
    /// changes". CloudKit then sends the push itself, so there is still no
    /// server of my own — and, because the alert text is filled in from the
    /// record's own fields, no silent wake-up is needed to compose it.
    ///
    /// Unlike `Beacon`, this record type does need queryable indexes on
    /// `groupCode` and `toSlot`. That cost is confined to `Poke`; reading a
    /// group is still four `recordID` fetches with no index at all.
    func subscribeToPokes(groupCode: String, slot: Int) async throws {
        let id = Self.subscriptionID(groupCode: groupCode, slot: slot)

        // Drop a subscription for a group we have left before making the new
        // one, or the old group would keep buzzing this phone forever.
        if let previous = Self.storedSubscriptionID, previous != id {
            _ = try? await database().deleteSubscription(withID: previous)
            Self.storedSubscriptionID = nil
        }

        let predicate = NSPredicate(format: "groupCode == %@ AND toSlot == %d",
                                    groupCode.uppercased(), slot)
        let subscription = CKQuerySubscription(recordType: Poke.recordType,
                                               predicate: predicate,
                                               subscriptionID: id,
                                               options: [.firesOnRecordCreation,
                                                         .firesOnRecordUpdate])

        let info = CKSubscription.NotificationInfo()
        // The sender's name comes out of the record, so one static subscription
        // covers all three possible pokers without a server composing anything.
        info.titleLocalizationKey = "POKE_TITLE"
        info.alertLocalizationKey = "POKE_BODY"
        info.alertLocalizationArgs = ["fromName"]
        info.soundName = "default"
        info.shouldBadge = true
        info.category = Self.notificationCategory
        // Carried in the payload so tapping can jump straight to that person.
        info.desiredKeys = Poke.payloadKeys
        subscription.notificationInfo = info

        do {
            _ = try await database().modifySubscriptions(saving: [subscription], deleting: [])
            Self.storedSubscriptionID = id
        } catch {
            throw Self.translate(error)
        }
    }

    func unsubscribeFromPokes() async throws {
        guard let id = Self.storedSubscriptionID else { return }
        Self.storedSubscriptionID = nil
        do {
            _ = try await database().deleteSubscription(withID: id)
        } catch let error as CKError where error.code == .unknownItem {
            return
        } catch {
            throw Self.translate(error)
        }
    }

    static let notificationCategory = "POKE"

    private static func subscriptionID(groupCode: String, slot: Int) -> String {
        "pokes-\(groupCode.uppercased())-\(slot)"
    }

    /// Which subscription this install currently holds. Kept on disk because it
    /// has to be deletable on a later launch, after the group code is gone.
    private static var storedSubscriptionID: String? {
        get { UserDefaults.standard.string(forKey: "pokeSubscriptionID") }
        set { UserDefaults.standard.set(newValue, forKey: "pokeSubscriptionID") }
    }

    nonisolated private static func translate(_ error: Error) -> Error {
        if error is CancellationError { return error }
        guard let ckError = error as? CKError else {
            return SyncError.underlying(error.localizedDescription)
        }
        switch ckError.code {
        case .operationCancelled:
            return CancellationError()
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
