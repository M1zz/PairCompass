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
    private var cachedContainer: CKContainer?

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
        cachedContainer = container
        cachedDatabase = database
        return database
    }

    /// The same container the widget reads, named in both entitlements files.
    static var defaultContainerIdentifier: String { SharedStore.cloudContainer }

    private func recordID(groupCode: String, slot: Int) -> CKRecord.ID {
        CKRecord.ID(recordName: BeaconSnapshot.recordName(groupCode: groupCode, slot: slot))
    }

    /// Writes my seat, and only if it is mine.
    ///
    /// A seat is one record that every phone in the group reads by name. It
    /// used to be saved blind ("last writer wins"), so two people who ended up
    /// on one seat took turns overwriting it and the name everyone else saw
    /// flipped between them. Now the server's copy is checked first — whose is
    /// it? — and the save carries its change tag, so if someone else claims the
    /// seat in between, the save fails instead of erasing them.
    func publish(_ snapshot: BeaconSnapshot) async throws {
        let id = recordID(groupCode: snapshot.groupCode, slot: snapshot.slot)
        var base: CKRecord?
        do {
            if let owned = ownedRecords[id] {
                base = owned
            } else {
                base = try await serverRecord(id)
            }
        } catch {
            throw Self.translate(error)
        }
        // A conflict or two can happen when phones claim a seat at once; more
        // than a few means something else is wrong.
        for _ in 0..<4 {
            if let base, !SeatClaim.mayWrite(base, as: snapshot.memberID) {
                ownedRecords[id] = nil
                throw SyncError.seatTaken
            }
            let record = base ?? CKRecord(recordType: BeaconSnapshot.recordType, recordID: id)
            snapshot.apply(to: record)
            strippedKeys.forEach { record[$0] = nil }
            do {
                ownedRecords[id] = try await save(record)
                if !strippedKeys.contains("appBuild") { recordsAppBuild = true }
                return
            } catch let error as CKError where error.code == .serverRecordChanged {
                // Changed since I last looked: decide again on the server's copy.
                base = error.serverRecord
                ownedRecords[id] = nil
            } catch let error as CKError where error.code == .unknownItem && base != nil {
                // Deleted since I last looked: the seat is empty, claim it afresh.
                base = nil
                ownedRecords[id] = nil
            } catch let error as CKError where Self.isSchemaRejection(error) {
                // Production has not been given the newer fields yet: drop the
                // newest group and try again, down to the plain beacon.
                guard let next = BeaconSnapshot.optionalKeyGroups.first(where: { !Set($0).isSubset(of: strippedKeys) })
                else { throw Self.translate(error) }
                strippedKeys.formUnion(next)
            } catch {
                ownedRecords[id] = nil
                throw Self.translate(error)
            }
        }
        throw SyncError.networkUnavailable
    }

    private(set) var recordsAppBuild = false

    /// The server's copy of each seat I last wrote, so the next write carries
    /// its change tag without fetching it first.
    private var ownedRecords: [CKRecord.ID: CKRecord] = [:]

    /// The seat's record as the server has it, nil when nobody sits there.
    private func serverRecord(_ id: CKRecord.ID) async throws -> CKRecord? {
        do {
            return try await database().record(for: id)
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    /// Optional fields this container turned out not to know, for this run.
    private var strippedKeys: Set<String> = []

    func accountName() async -> String? {
        _ = await database()
        return try? await cachedContainer?.userRecordID().recordName
    }

    private func save(_ record: CKRecord) async throws -> CKRecord {
        // .ifServerRecordUnchanged: a new record fails if the seat was claimed
        // meanwhile, a fetched one fails if it changed since. A seat record may
        // have been created by another iCloud account (an abandoned seat taken
        // over), so the `_icloud` role must have Write on these record types in
        // CloudKit: with the default creator-only write, the save fails with
        // "WRITE operation not permitted".
        let results = try await database().modifyRecords(saving: [record],
                                                       deleting: [],
                                                       savePolicy: .ifServerRecordUnchanged,
                                                       atomically: true)
        switch results.saveResults[record.recordID] {
        case .success(let saved): return saved
        case .failure(let error): throw error
        case nil: return record
        }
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

    func fetchGroupState(code: String) async throws -> GroupState {
        do {
            return try await BeaconSnapshot.fetchGroupState(code: code, from: database())
        } catch {
            throw Self.translate(error)
        }
    }

    /// Takes my record off the seat, and only mine: someone else may be sitting
    /// there by now, and deleting their record would make them vanish.
    func withdraw(groupCode: String, slot: Int, memberID: String) async throws {
        let id = recordID(groupCode: groupCode, slot: slot)
        do {
            let database = await database()
            let record = try await database.record(for: id)
            guard record["memberID"] as? String == memberID else { return }
            _ = try await database.deleteRecord(withID: id)
            ownedRecords[id] = nil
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
        let id = CKRecord.ID(recordName: Poke.recordName(kind: poke.kind,
                                                         groupCode: poke.groupCode,
                                                         fromSlot: poke.fromSlot,
                                                         toSlot: poke.toSlot))
        let record = CKRecord(recordType: Poke.recordType(for: poke.kind), recordID: id)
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
    func syncPokeSubscriptions(_ seats: [Seat]) async throws {
        // Two per group: 마주보자 and 보고 있어요.
        var wanted: [String: (Seat, Poke.Kind)] = [:]
        for seat in seats {
            for kind in Poke.Kind.allCases {
                wanted[Self.subscriptionID(kind: kind, groupCode: seat.groupCode, slot: seat.slot)] = (seat, kind)
            }
        }
        let stale = Self.storedSubscriptionIDs.subtracting(wanted.keys)
        let missing = wanted.filter { !Self.storedSubscriptionIDs.contains($0.key) }
        guard !stale.isEmpty || !missing.isEmpty else { return }
        do {
            let saving = missing.map { Self.subscription(id: $0.key, seat: $0.value.0, kind: $0.value.1) }
            _ = try await database().modifySubscriptions(saving: saving, deleting: Array(stale))
            Self.storedSubscriptionIDs = Set(wanted.keys)
        } catch let error as CKError where error.code == .partialFailure {
            // A stale ID the server no longer has is not worth failing over.
            let failed = Set((error.partialErrorsByItemID ?? [:]).keys.compactMap { $0 as? String })
            Self.storedSubscriptionIDs = Set(wanted.keys).subtracting(failed.intersection(missing.keys))
        } catch {
            throw Self.translate(error)
        }
    }

    /// "Tell this device whenever a Poke addressed to my seat in this group
    /// appears or changes." CloudKit sends the push itself, so there is still
    /// no server of my own — and, because the alert text is filled in from the
    /// record's own fields, no silent wake-up is needed to compose it.
    ///
    /// Unlike `Beacon`, this record type needs queryable indexes on `groupCode`
    /// and `toSlot`. That cost is confined to `Poke`.
    private static func subscription(id: String, seat: Seat, kind: Poke.Kind) -> CKQuerySubscription {
        let predicate = NSPredicate(format: "groupCode == %@ AND toSlot == %d",
                                    seat.groupCode.uppercased(), seat.slot)
        let subscription = CKQuerySubscription(recordType: Poke.recordType(for: kind),
                                               predicate: predicate,
                                               subscriptionID: id,
                                               options: [.firesOnRecordCreation, .firesOnRecordUpdate])
        let info = CKSubscription.NotificationInfo()
        // The sender's name comes out of the record, so one static subscription
        // covers all three possible pokers without a server composing anything.
        info.titleLocalizationKey = kind == .invite ? "POKE_TITLE" : "GLANCE_TITLE"
        info.alertLocalizationKey = kind == .invite ? "POKE_BODY" : "GLANCE_BODY"
        info.alertLocalizationArgs = ["fromName"]
        info.soundName = "default"
        info.shouldBadge = true
        info.category = notificationCategory
        // Carried in the payload so tapping can jump straight to that person.
        info.desiredKeys = Poke.payloadKeys
        subscription.notificationInfo = info
        return subscription
    }

    static let notificationCategory = "POKE"

    /// The 마주보자 ID is the one older builds used, so their subscription is kept.
    private static func subscriptionID(kind: Poke.Kind, groupCode: String, slot: Int) -> String {
        let prefix = kind == .invite ? "pokes" : "glances"
        return "\(prefix)-\(groupCode.uppercased())-\(slot)"
    }

    /// Which subscriptions this install holds. Kept on disk because they have
    /// to be deletable on a later launch, after a group code is gone. Builds
    /// before several groups kept a single ID under the old key.
    private static var storedSubscriptionIDs: Set<String> {
        get {
            let defaults = UserDefaults.standard
            var ids = Set(defaults.stringArray(forKey: "pokeSubscriptionIDs") ?? [])
            if let old = defaults.string(forKey: "pokeSubscriptionID") { ids.insert(old) }
            return ids
        }
        set {
            UserDefaults.standard.set(Array(newValue).sorted(), forKey: "pokeSubscriptionIDs")
            UserDefaults.standard.removeObject(forKey: "pokeSubscriptionID")
        }
    }

    // MARK: - Old positions and the provision record

    /// There is no server to sweep old positions, so whoever next opens the
    /// group does it. Checked again on the server's copy: the sitter may have
    /// come back in between, and then the save fails and theirs stays.
    func clearOldLocation(groupCode: String, slot: Int) async throws {
        do {
            guard let record = try await serverRecord(recordID(groupCode: groupCode, slot: slot)),
                  let updatedAt = record["updatedAt"] as? Date, !SeatClaim.holds(updatedAt: updatedAt)
            else { return }
            record["latitude"] = nil
            record["longitude"] = nil
            _ = try await save(record)
        } catch let error as CKError where error.code == .serverRecordChanged {
            return
        } catch {
            throw Self.translate(error)
        }
    }

    func saveProvision(_ entry: ProvisionEntry, memberID: String) async throws {
        let id = CKRecord.ID(recordName: ProvisionEntry.recordName(memberID: memberID, entryID: entry.id))
        let record = CKRecord(recordType: ProvisionEntry.recordType, recordID: id)
        record["memberID"] = memberID as CKRecordValue
        record["groupCode"] = entry.groupCode as CKRecordValue
        record["recipients"] = entry.recipients.isEmpty ? nil : entry.recipients.map(\.memberID) as CKRecordValue
        record["firstAt"] = entry.firstAt as CKRecordValue
        record["lastAt"] = entry.lastAt as CKRecordValue
        record["count"] = entry.count as CKRecordValue
        do {
            let result = try await database().modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
            if case .failure(let error) = result.saveResults[id] { throw error }
        } catch {
            throw Self.translate(error)
        }
    }

    func deleteProvisions(_ entryIDs: [String], memberID: String) async throws {
        let ids = entryIDs.map { CKRecord.ID(recordName: ProvisionEntry.recordName(memberID: memberID, entryID: $0)) }
        do {
            // CloudKit takes at most 400 at a time.
            for start in stride(from: 0, to: ids.count, by: 300) {
                let batch = Array(ids[start..<min(start + 300, ids.count)])
                let result = try await database().modifyRecords(saving: [], deleting: batch, atomically: false)
                for case .failure(let error) in result.deleteResults.values
                where (error as? CKError)?.code != .unknownItem { throw error }
            }
        } catch {
            throw Self.translate(error)
        }
    }

    // MARK: - 만나기 약속

    /// The server's copy of each promise, so a change carries its change tag.
    private var meetupRecords: [CKRecord.ID: CKRecord] = [:]

    func fetchMeetups(ids: [String]) async throws -> [Meetup] {
        do {
            let results = try await database().records(for: ids.map { CKRecord.ID(recordName: $0) })
            var found: [Meetup] = []
            for (id, result) in results {
                switch result {
                case .success(let record):
                    meetupRecords[id] = record
                    if let meetup = Meetup(record: record) { found.append(meetup) }
                case .failure(let error) where (error as? CKError)?.code == .unknownItem:
                    meetupRecords[id] = nil
                case .failure(let error):
                    // One that failed to load must not look called off.
                    throw error
                }
            }
            return found
        } catch {
            throw Self.translate(error)
        }
    }

    /// The other side writes this record too, so the `_icloud` role must have
    /// Write on `Meetup`, as on `Beacon`.
    func saveMeetup(_ meetup: Meetup) async throws {
        let id = CKRecord.ID(recordName: meetup.id)
        let record = meetupRecords[id] ?? CKRecord(recordType: Meetup.recordType, recordID: id)
        meetup.apply(to: record)
        do {
            meetupRecords[id] = try await save(record)
        } catch let error as CKError where error.code == .serverRecordChanged {
            meetupRecords[id] = error.serverRecord
            throw SyncError.meetupChanged
        } catch {
            meetupRecords[id] = nil
            throw Self.translate(error)
        }
    }

    /// Three per group, one per thing worth saying: asked, agreed, called off.
    /// Kept apart from the pokes so a container without `Meetup` yet cannot
    /// take 마주보자 down with it.
    func syncMeetupSubscriptions(_ seats: [Seat]) async throws {
        let key = "meetupSubscriptionIDs"
        let stored = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        var wanted: [String: CKQuerySubscription] = [:]
        for seat in seats {
            for state in [Meetup.State.pending, .agreed, .off] {
                let id = "meetups-\(state.rawValue)-\(seat.groupCode.uppercased())-\(seat.slot)"
                wanted[id] = Self.meetupSubscription(id: id, seat: seat, state: state)
            }
        }
        let missing = wanted.filter { !stored.contains($0.key) }
        let stale = stored.subtracting(wanted.keys)
        guard !missing.isEmpty || !stale.isEmpty else { return }
        do {
            let result = try await database().modifySubscriptions(saving: Array(missing.values), deleting: Array(stale))
            let failed = result.saveResults.filter { if case .failure = $0.value { return true } else { return false } }
            UserDefaults.standard.set(wanted.keys.filter { failed[$0] == nil }.sorted(), forKey: key)
            if case .failure(let error)? = failed.values.first { throw error }
        } catch {
            throw Self.translate(error)
        }
    }

    private static func meetupSubscription(id: String, seat: Seat, state: Meetup.State) -> CKQuerySubscription {
        let subscription = CKQuerySubscription(
            recordType: Meetup.recordType,
            predicate: NSPredicate(format: "groupCode == %@ AND notifySlot == %d AND state == %@",
                                   seat.groupCode.uppercased(), seat.slot, state.rawValue),
            subscriptionID: id,
            options: [.firesOnRecordCreation, .firesOnRecordUpdate])
        let info = CKSubscription.NotificationInfo()
        let words: String
        switch state {
        case .pending: words = "MEETUP_ASKED"
        case .agreed: words = "MEETUP_AGREED"
        case .off: words = "MEETUP_OFF"
        }
        info.titleLocalizationKey = words + "_TITLE"
        info.alertLocalizationKey = words + "_BODY"
        info.alertLocalizationArgs = ["changedByName"]
        info.soundName = "default"
        info.shouldBadge = true
        info.category = PushService.meetupCategory
        info.desiredKeys = Meetup.payloadKeys
        // Wakes the app for a moment to plan (or drop) the alarm for the agreed
        // time. It reads the promise and nothing else: no position is involved.
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info
        return subscription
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
