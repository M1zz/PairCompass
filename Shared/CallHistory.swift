import CloudKit
import Foundation

/// The times someone in the group called me, newest first: 마주보자 (asked me
/// to turn to them) or 보고 있어요 (told me they already were).
///
/// Read straight from the call records, not from notifications, so it fills
/// up even with notifications turned off. Each record is rewritten on every
/// call, so one read sees the latest call per person and kind; the history
/// grows as the widget keeps reading.
struct CallHistory: Codable, Equatable {

    struct Call: Codable, Equatable, Identifiable {
        enum Kind: String, Codable {
            case invite
            case glance
        }

        var kind: Kind
        var fromSlot: Int
        var name: String
        var at: Date

        var id: String { "\(kind.rawValue)-\(fromSlot)-\(Int(at.timeIntervalSince1970))" }
    }

    static let limit = 50
    /// Older calls are not worth showing as news.
    static let maxAge: TimeInterval = 7 * 24 * 3600

    private(set) var calls: [Call] = []

    /// Returns true when anything was new.
    @discardableResult
    mutating func note(_ incoming: [Call], now: Date = Date()) -> Bool {
        var changed = false
        for call in incoming where now.timeIntervalSince(call.at) < Self.maxAge {
            guard !calls.contains(where: { $0.id == call.id }) else { continue }
            calls.append(call)
            changed = true
        }
        guard changed else { return false }
        calls.sort { $0.at > $1.at }
        if calls.count > Self.limit { calls.removeLast(calls.count - Self.limit) }
        return true
    }

    var latest: Call? { calls.first }

    func today(_ now: Date = Date(), calendar: Calendar = .current) -> [Call] {
        calls.filter { calendar.isDate($0.at, inSameDayAs: now) }
    }
}

// MARK: - Reading the call records

extension CallHistory {

    /// The record type each kind of call is written as (see `Poke`).
    static let recordTypes: [(type: String, kind: Call.Kind)] = [("Poke", .invite), ("Glance", .glance)]

    /// Calls addressed to my seat in one group. Uses the same indexed fields
    /// the push subscriptions already rely on.
    static func fetch(code: String, toSlot: Int, from database: CKDatabase) async throws -> [Call] {
        var calls: [Call] = []
        for (type, kind) in recordTypes {
            let predicate = NSPredicate(format: "groupCode == %@ AND toSlot == %d", code.uppercased(), toSlot)
            let (matches, _) = try await database.records(matching: CKQuery(recordType: type, predicate: predicate),
                                                          resultsLimit: 10)
            for (_, result) in matches {
                guard let record = try? result.get(), let at = record["sentAt"] as? Date else { continue }
                calls.append(Call(kind: kind,
                                  fromSlot: (record["fromSlot"] as? Int) ?? 0,
                                  name: record["fromName"] as? String ?? "",
                                  at: at))
            }
        }
        return calls
    }
}
