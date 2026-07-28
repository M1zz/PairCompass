import CoreBluetooth
import CoreLocation
import Foundation
import Observation

/// How close a member is, as heard over Bluetooth. No direction — radio signal
/// strength says "how far", never "which way".
struct BeaconProximity: Equatable {
    /// Apple's own smoothed estimate, in metres. Treated as a rough bucket
    /// rather than a measurement, because that is what it is.
    var distance: CLLocationDistance
    var proximity: CLProximity
    var rssi: Int
    var updatedAt: Date

    /// Longer than the UWB window: this signal updates about once a second and
    /// drops out constantly as bodies move between the phones.
    var isFresh: Bool {
        Date().timeIntervalSince(updatedAt) < 15
    }

    /// What can honestly be said out loud.
    var label: String {
        switch proximity {
        case .immediate: return "바로 옆"
        case .near: return "가까움"
        case .far: return "멂"
        default: return "측정 중"
        }
    }
}

/// The fallback for phones without UWB, which is every iPhone SE and 16e, and
/// for the stretch where UWB has not locked on yet.
///
/// Each phone both *is* a beacon and *listens* for beacons: the group code
/// becomes the major value, the seat number the minor, so a reading identifies
/// the member without any extra round trip.
///
/// Two limits are baked in and neither can be engineered away:
///  - Apple calls the distance "accuracy" specifically to discourage using it
///    as a distance. It lags real movement by many seconds.
///  - Advertising only runs in the foreground. The whole app is foreground-only,
///    so this costs nothing here.
@Observable
final class BeaconProximityService: NSObject {

    /// One fixed UUID for the app; the group code and seat live in major/minor.
    static let beaconUUID = UUID(uuidString: "5B4F1E2C-9A73-4D18-A6C5-7E3D2B8F0A41")!

    /// Live proximity keyed by the peer's seat number.
    private(set) var readings: [Int: BeaconProximity] = [:]

    /// True once the radio is actually transmitting.
    private(set) var isAdvertising = false

    /// Set when Bluetooth is off or the user said no, so the UI can say why
    /// this is quiet instead of pretending it works.
    private(set) var unavailableReason: String?

    /// Created lazily: instantiating it is what triggers the Bluetooth prompt,
    /// and a user who never joins a real group should never see that prompt.
    private var peripheral: CBPeripheralManager?
    private let location = CLLocationManager()

    private var groupCode: String?
    private var mySlot: Int = 0
    private var condition: CLBeaconIdentityConstraint?

    override init() {
        super.init()
        location.delegate = self
    }

    // MARK: - Lifecycle

    func start(groupCode: String, slot: Int) {
        guard CLLocationManager.isMonitoringAvailable(for: CLBeaconRegion.self) else {
            unavailableReason = "이 기기에서는 블루투스 거리 측정을 쓸 수 없습니다"
            return
        }
        guard self.groupCode != groupCode || mySlot != slot else { return }

        stop()
        self.groupCode = groupCode
        self.mySlot = slot

        let condition = CLBeaconIdentityConstraint(uuid: Self.beaconUUID,
                                                  major: Self.major(for: groupCode))
        self.condition = condition
        location.startRangingBeacons(satisfying: condition)

        if peripheral == nil {
            peripheral = CBPeripheralManager(delegate: self, queue: nil)
        } else {
            startAdvertising()
        }
    }

    func stop() {
        if let condition {
            location.stopRangingBeacons(satisfying: condition)
        }
        condition = nil
        peripheral?.stopAdvertising()
        isAdvertising = false
        groupCode = nil
        mySlot = 0
        readings.removeAll()
    }

    // MARK: - Advertising

    private func startAdvertising() {
        guard let groupCode, mySlot > 0, let peripheral, peripheral.state == .poweredOn else { return }

        let region = CLBeaconRegion(uuid: Self.beaconUUID,
                                    major: Self.major(for: groupCode),
                                    minor: CLBeaconMinorValue(mySlot),
                                    identifier: "paircompass-\(groupCode)-\(mySlot)")
        // -59 dBm is the conventional one-metre reference for iBeacon; every
        // receiver's distance estimate is calibrated against it.
        guard let payload = region.peripheralData(withMeasuredPower: -59) as? [String: Any] else { return }

        peripheral.startAdvertising(payload)
        isAdvertising = true
        unavailableReason = nil
    }

    /// Folds the 8-character code into the 16 bits iBeacon gives us. Collisions
    /// are possible but harmless: the seat still has to match, and a stranger's
    /// beacon only ever adds a distance we would otherwise not have.
    static func major(for code: String) -> CLBeaconMajorValue {
        var hash: UInt16 = 0
        for byte in code.uppercased().utf8 {
            hash = hash &* 31 &+ UInt16(byte)
        }
        return CLBeaconMajorValue(hash)
    }
}

// MARK: - CBPeripheralManagerDelegate

extension BeaconProximityService: CBPeripheralManagerDelegate {
    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        switch peripheral.state {
        case .poweredOn:
            unavailableReason = nil
            startAdvertising()
        case .poweredOff:
            isAdvertising = false
            unavailableReason = "블루투스가 꺼져 있어 거리 보조 측정을 쓸 수 없습니다"
        case .unauthorized:
            isAdvertising = false
            unavailableReason = "블루투스 권한이 없어 거리 보조 측정을 쓸 수 없습니다"
        default:
            isAdvertising = false
        }
    }
}

// MARK: - CLLocationManagerDelegate

extension BeaconProximityService: CLLocationManagerDelegate {
    func locationManager(_ manager: CLLocationManager,
                         didRange beacons: [CLBeacon],
                         satisfying beaconConstraint: CLBeaconIdentityConstraint) {
        var updated: [Int: BeaconProximity] = [:]
        for beacon in beacons {
            let slot = Int(truncating: beacon.minor)
            // My own advertisement never comes back to me, but be explicit.
            guard slot != mySlot, GroupSlot.all.contains(slot) else { continue }
            // A negative accuracy means the estimate could not be worked out.
            guard beacon.accuracy >= 0 else { continue }
            updated[slot] = BeaconProximity(distance: beacon.accuracy,
                                            proximity: beacon.proximity,
                                            rssi: beacon.rssi,
                                            updatedAt: Date())
        }
        // Keep still-fresh readings for seats that dropped out of this sweep;
        // beacons flicker constantly and the list would otherwise strobe.
        for (slot, previous) in readings where updated[slot] == nil && previous.isFresh {
            updated[slot] = previous
        }
        readings = updated
    }

    func locationManager(_ manager: CLLocationManager,
                         didFailRangingFor beaconConstraint: CLBeaconIdentityConstraint,
                         error: Error) {
        readings.removeAll()
    }
}
