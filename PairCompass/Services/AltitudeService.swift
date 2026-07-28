import CoreMotion
import Foundation
import Observation

/// The barometer. Publishes the raw pressure, which is the only reading that
/// can be compared between two phones — relative altitude is measured from
/// wherever each phone happened to start, so it means nothing across devices.
@Observable
final class AltitudeService {

    /// Kilopascals. Nil until the first sample arrives.
    private(set) var pressureKPa: Double?
    /// Metres above sea level, on the hardware that fuses pressure with weather
    /// data (iPhone 12 and later). Nil elsewhere.
    private(set) var absoluteAltitude: Double?
    private(set) var updatedAt: Date?

    let isAvailable: Bool = CMAltimeter.isRelativeAltitudeAvailable()

    private let altimeter = CMAltimeter()
    private var isRunning = false

    /// Denied means the user turned off Motion & Fitness for the app.
    var isDenied: Bool {
        CMAltimeter.authorizationStatus() == .denied ||
        CMAltimeter.authorizationStatus() == .restricted
    }

    func start() {
        guard isAvailable, !isRunning else { return }
        isRunning = true

        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            self.pressureKPa = data.pressure.doubleValue
            self.updatedAt = Date()
        }

        if CMAltimeter.isAbsoluteAltitudeAvailable() {
            altimeter.startAbsoluteAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let self, let data else { return }
                self.absoluteAltitude = data.altitude
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        altimeter.stopRelativeAltitudeUpdates()
        if CMAltimeter.isAbsoluteAltitudeAvailable() {
            altimeter.stopAbsoluteAltitudeUpdates()
        }
    }
}
