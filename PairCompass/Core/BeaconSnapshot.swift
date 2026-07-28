import CloudKit
import CoreLocation
import Foundation

/// One member's last known position inside a group.
/// This is the only payload that ever travels between the phones.
///
/// A group is four fixed seats, so a record name is derivable
/// (`beacon-<GROUP>-<slot>`) and reading the whole group is four
/// `recordID` fetches — no queryable index to configure in CloudKit.
struct BeaconSnapshot: Equatable, Identifiable {
    var groupCode: String
    /// 1...4. Also decides the arrow colour on every device.
    var slot: Int
    /// Stable per install, so a member can reclaim their own seat after a restart.
    var memberID: String
    var displayName: String
    var latitude: CLLocationDegrees
    var longitude: CLLocationDegrees
    var horizontalAccuracy: CLLocationDistance
    var updatedAt: Date
    /// Barometric pressure in kilopascals — how "same floor or not" is decided.
    /// Nil on hardware without a barometer, or when Motion access is off.
    var pressureKPa: Double?
    /// NearbyInteraction discovery tokens, one per peer seat, keyed by that seat.
    /// Empty on devices without UWB.
    var nearbyTokens: [Int: Data]

    var id: String { "\(groupCode)-\(slot)" }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// A beacon that has not been refreshed in a while is shown as "stale"
    /// so the needle is never silently trusted.
    var isStale: Bool {
        Date().timeIntervalSince(updatedAt) > 120
    }

    /// After this long the seat is treated as abandoned and can be reused.
    var isExpired: Bool {
        Date().timeIntervalSince(updatedAt) > 900
    }

    init(groupCode: String,
         slot: Int,
         memberID: String,
         displayName: String,
         coordinate: CLLocationCoordinate2D,
         horizontalAccuracy: CLLocationDistance,
         updatedAt: Date,
         pressureKPa: Double? = nil,
         nearbyTokens: [Int: Data] = [:]) {
        self.groupCode = groupCode
        self.slot = slot
        self.memberID = memberID
        self.displayName = displayName
        self.latitude = coordinate.latitude
        self.longitude = coordinate.longitude
        self.horizontalAccuracy = horizontalAccuracy
        self.updatedAt = updatedAt
        self.pressureKPa = pressureKPa
        self.nearbyTokens = nearbyTokens
    }
}

// MARK: - CloudKit bridging

extension BeaconSnapshot {

    static let recordType = "Beacon"

    static func recordName(groupCode: String, slot: Int) -> String {
        "beacon-\(groupCode.uppercased())-\(slot)"
    }

    private static func tokenKey(for slot: Int) -> String { "niToken\(slot)" }

    init?(record: CKRecord) {
        guard record.recordType == Self.recordType,
              let latitude = record["latitude"] as? Double,
              let longitude = record["longitude"] as? Double,
              let updatedAt = record["updatedAt"] as? Date
        else { return nil }

        var tokens: [Int: Data] = [:]
        for slot in GroupSlot.all {
            if let data = record[Self.tokenKey(for: slot)] as? Data {
                tokens[slot] = data
            }
        }

        self.init(groupCode: record["groupCode"] as? String ?? "",
                  slot: (record["slot"] as? Int) ?? 1,
                  memberID: record["memberID"] as? String ?? "",
                  displayName: record["displayName"] as? String ?? "친구",
                  coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                  horizontalAccuracy: record["horizontalAccuracy"] as? Double ?? -1,
                  updatedAt: updatedAt,
                  pressureKPa: record["pressureKPa"] as? Double,
                  nearbyTokens: tokens)
    }

    func apply(to record: CKRecord) {
        record["groupCode"] = groupCode as CKRecordValue
        record["slot"] = slot as CKRecordValue
        record["memberID"] = memberID as CKRecordValue
        record["displayName"] = displayName as CKRecordValue
        record["latitude"] = latitude as CKRecordValue
        record["longitude"] = longitude as CKRecordValue
        record["horizontalAccuracy"] = horizontalAccuracy as CKRecordValue
        record["updatedAt"] = updatedAt as CKRecordValue
        record["pressureKPa"] = pressureKPa as CKRecordValue?
        for slot in GroupSlot.all {
            record[Self.tokenKey(for: slot)] = nearbyTokens[slot] as CKRecordValue?
        }
    }
}
