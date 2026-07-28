import CoreLocation
import Foundation

/// Pure math helpers. No state, easy to unit test.
enum Geo {

    /// Wraps any angle into the 0..<360 range.
    static func normalized(_ degrees: Double) -> Double {
        let value = degrees.truncatingRemainder(dividingBy: 360)
        return value < 0 ? value + 360 : value
    }

    /// Signed shortest rotation (-180...180) to get from `current` to `target`.
    /// Used so the needle never spins the long way around at the 359 -> 0 seam.
    static func shortestDelta(from current: Double, to target: Double) -> Double {
        var delta = (target - current).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return delta
    }

    /// Initial great-circle bearing, in degrees clockwise from true north.
    static func bearing(from origin: CLLocationCoordinate2D,
                        to destination: CLLocationCoordinate2D) -> Double {
        let lat1 = origin.latitude * .pi / 180
        let lat2 = destination.latitude * .pi / 180
        let deltaLon = (destination.longitude - origin.longitude) * .pi / 180

        let y = sin(deltaLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(deltaLon)
        return normalized(atan2(y, x) * 180 / .pi)
    }

    /// The inverse of `bearing(from:to:)`: walk `distance` metres from `origin`
    /// along `bearing`. Used to place the demo partner at an exact spot.
    static func coordinate(from origin: CLLocationCoordinate2D,
                           bearing: Double,
                           distance: CLLocationDistance) -> CLLocationCoordinate2D {
        let earthRadius = 6_371_000.0
        let angular = distance / earthRadius
        let theta = bearing * .pi / 180
        let lat1 = origin.latitude * .pi / 180
        let lon1 = origin.longitude * .pi / 180

        let lat2 = asin(sin(lat1) * cos(angular) + cos(lat1) * sin(angular) * cos(theta))
        let lon2 = lon1 + atan2(sin(theta) * sin(angular) * cos(lat1),
                                cos(angular) - sin(lat1) * sin(lat2))

        // Keep the longitude in -180...180 after the addition.
        let degrees = lon2 * 180 / .pi
        let wrapped = (degrees + 540).truncatingRemainder(dividingBy: 360) - 180
        return CLLocationCoordinate2D(latitude: lat2 * 180 / .pi, longitude: wrapped)
    }

    static func distance(from origin: CLLocationCoordinate2D,
                         to destination: CLLocationCoordinate2D) -> CLLocationDistance {
        let a = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
        let b = CLLocation(latitude: destination.latitude, longitude: destination.longitude)
        return a.distance(from: b)
    }

    static func formattedDistance(_ meters: CLLocationDistance) -> String {
        if meters < 1_000 { return "\(Int(meters.rounded()))" }
        if meters < 10_000 { return String(format: "%.2f", meters / 1_000) }
        return String(format: "%.1f", meters / 1_000)
    }

    static func distanceUnit(_ meters: CLLocationDistance) -> String {
        meters < 1_000 ? "m" : "km"
    }

    /// Korean 8-point compass label for an absolute bearing.
    static func compassPoint(for degrees: Double) -> String {
        let names = ["북", "북동", "동", "남동", "남", "남서", "서", "북서"]
        let index = Int((normalized(degrees) + 22.5) / 45) % 8
        return names[index]
    }

    /// "방금 전" / "3분 전" style relative label.
    static func freshnessLabel(for date: Date, now: Date = Date()) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 10 { return "방금 전" }
        if seconds < 60 { return "\(seconds)초 전" }
        if seconds < 3_600 { return "\(seconds / 60)분 전" }
        if seconds < 86_400 { return "\(seconds / 3_600)시간 전" }
        return "\(seconds / 86_400)일 전"
    }
}
