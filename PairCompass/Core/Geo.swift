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

    /// How far off an on-screen angle is from straight ahead, 0...180.
    static func offAxis(_ screenAngle: Double) -> Double {
        let angle = normalized(screenAngle)
        return min(angle, 360 - angle)
    }

    /// Initial great-circle bearing, in degrees clockwise from true north.
    ///
    /// Two people who each follow this bearing are facing each other along the
    /// shortest line over the Earth — which is the whole idea of the app.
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

    /// About 500 m: what everyone gets by default.
    static let coarseStep = 0.005
    /// About 25 m: only while someone in the group is already nearby.
    /// A whole multiple of it is `coarseStep`, so every coarse point is also a fine one.
    static let fineStep = 0.00025

    /// Snaps a coordinate to a grid before it is shared.
    ///
    /// Facing someone needs a direction, not an address. Once two people are a
    /// few kilometres apart, half a kilometre moves the arrow by a few degrees
    /// at most, so far apart the exact spot never has to leave the phone. Only
    /// when somebody is already within `nearbyRange` — they know roughly where
    /// I am anyway — does the finer grid go out, so we can still find each other.
    static func blurred(_ coordinate: CLLocationCoordinate2D, precise: Bool = false) -> CLLocationCoordinate2D {
        let step = precise ? fineStep : coarseStep
        func snap(_ value: Double) -> Double { (value / step).rounded() * step }
        return CLLocationCoordinate2D(latitude: snap(coordinate.latitude),
                                      longitude: snap(coordinate.longitude))
    }

    /// True when a shared position sits on the 500 m grid, i.e. was not sent finely.
    static func isCoarse(_ coordinate: CLLocationCoordinate2D) -> Bool {
        func onGrid(_ value: Double) -> Bool {
            let steps = value / coarseStep
            return abs(steps - steps.rounded()) < 1e-6
        }
        return onGrid(coordinate.latitude) && onGrid(coordinate.longitude)
    }

    /// Within this, both phones switch to the fine grid.
    static let nearbyRange: CLLocationDistance = 2_000

    /// Below this a 500 m position cannot give a trustworthy direction.
    static let coarseDirectionFloor: CLLocationDistance = 1_500
    /// Below this even a 25 m position cannot (before my own GPS error is added).
    static let fineDirectionFloor: CLLocationDistance = 40

    /// "1,150 km" / "800 m", in the reader's own number format and units.
    static func formattedDistance(_ meters: CLLocationDistance) -> String {
        let measurement = Measurement(value: meters, unit: UnitLength.meters)
        return measurement.formatted(.measurement(width: .abbreviated,
                                                  usage: .road,
                                                  numberFormatStyle: .number.precision(.fractionLength(0))))
    }
}
