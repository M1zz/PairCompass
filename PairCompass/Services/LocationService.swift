import CoreLocation
import Observation

/// Thin observable wrapper around CLLocationManager.
/// Publishes exactly what the compass needs: where I am, and where the phone points.
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {

    private let manager = CLLocationManager()

    private(set) var location: CLLocation?
    /// Degrees clockwise from true north (falls back to magnetic north).
    private(set) var heading: Double?
    private(set) var headingAccuracy: Double?
    private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined

    /// Called on every heading change, so facing can be decided without
    /// waiting for a view to redraw.
    var onHeadingChange: (() -> Void)?

    let isHeadingHardwareAvailable = CLLocationManager.headingAvailable()

    /// False under "approximate location", where there is no fine fix to share.
    var hasFullAccuracy: Bool { manager.accuracyAuthorization == .fullAccuracy }

    /// A city-block fix normally; a GPS-grade one while somebody is nearby,
    /// because then a few dozen metres decide which way the arrow points.
    var isPrecise = false {
        didSet {
            guard isPrecise != oldValue else { return }
            manager.desiredAccuracy = isPrecise ? kCLLocationAccuracyNearestTenMeters : kCLLocationAccuracyHundredMeters
            manager.distanceFilter = isPrecise ? 10 : 100
        }
    }

    var isAuthorized: Bool {
        authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways
    }

    override init() {
        super.init()
        manager.delegate = self
        // Facing someone needs a direction, not an address: a city-block fix is
        // plenty while nobody is near (see `isPrecise`).
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 100        // metres
        manager.headingFilter = 1           // degrees
        manager.headingOrientation = .portrait
        authorizationStatus = manager.authorizationStatus
    }

    /// False until the location terms are agreed to: a permission granted
    /// earlier must not start the updates by itself.
    var mayStart = true

    func requestAuthorization() {
        guard authorizationStatus == .notDetermined else { return }
        manager.requestWhenInUseAuthorization()
    }

    func start() {
        guard isAuthorized else { return }
        manager.startUpdatingLocation()
        if isHeadingHardwareAvailable {
            manager.startUpdatingHeading()
        }
    }

    /// Which way the phone points, and nothing about where it is. Needs no
    /// permission; the demo uses it before the location terms are agreed to.
    func startHeadingOnly() {
        if isHeadingHardwareAvailable { manager.startUpdatingHeading() }
    }

    /// Waiting for a single fix (Siri, with the app in the background).
    private var oneShotWaiters: [CheckedContinuation<CLLocation?, Never>] = []

    /// One fix without starting continuous updates. Nil without permission or
    /// when CoreLocation cannot find one.
    func requestOnce() async -> CLLocation? {
        guard isAuthorized else { return nil }
        return await withCheckedContinuation { continuation in
            oneShotWaiters.append(continuation)
            if oneShotWaiters.count == 1 { manager.requestLocation() }
        }
    }

    private func finishOneShot(_ location: CLLocation?) {
        let waiters = oneShotWaiters
        oneShotWaiters = []
        waiters.forEach { $0.resume(returning: location) }
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.stopUpdatingHeading()
    }

    // MARK: - CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        if isAuthorized, mayStart { start() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last, latest.horizontalAccuracy >= 0 else { return }
        location = latest
        finishOneShot(latest)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { return }
        headingAccuracy = newHeading.headingAccuracy
        heading = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        onHeadingChange?()
    }

    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool {
        true
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Transient CoreLocation errors are expected indoors; the UI already
        // shows staleness, so there is nothing useful to surface here.
        finishOneShot(nil)
    }
}
