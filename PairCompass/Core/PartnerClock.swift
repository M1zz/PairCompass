import CoreLocation
import Foundation

/// What time it is where they are.
///
/// Nothing new is shared for this: the zone comes from the (blurred) position
/// they already send, so it also works with someone on an older version.
enum PartnerClock {
    /// Closer than this it is as good as the same clock, so nothing is looked up.
    static let minimumDistance: CLLocationDistance = 100_000

    /// Their clock right now, or nil when it reads the same as mine.
    /// The weekday comes along only when it is a different day there.
    static func text(at now: Date, there: TimeZone, here: TimeZone = .current, locale: Locale = .current) -> String? {
        guard there.secondsFromGMT(for: now) != here.secondsFromGMT(for: now) else { return nil }
        var style = Date.FormatStyle(locale: locale, timeZone: there).hour().minute()
        if day(now, in: there) != day(now, in: here) { style = style.weekday(.abbreviated) }
        return now.formatted(style)
    }

    private static func day(_ date: Date, in zone: TimeZone) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.dateComponents([.year, .month, .day], from: date)
    }
}

/// Finds the time zone of a place, once per roughly 50 km square.
actor TimeZoneLookup {
    static let shared = TimeZoneLookup()
    private var known: [String: TimeZone] = [:]

    static func cell(_ coordinate: CLLocationCoordinate2D) -> String {
        "\(Int((coordinate.latitude * 2).rounded())),\(Int((coordinate.longitude * 2).rounded()))"
    }

    /// nil when offline or in the middle of the sea; asked again next time.
    func zone(at coordinate: CLLocationCoordinate2D) async -> TimeZone? {
        let cell = Self.cell(coordinate)
        if let zone = known[cell] { return zone }
        let place = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let zone = try? await CLGeocoder().reverseGeocodeLocation(place).first?.timeZone
        if let zone { known[cell] = zone }
        return zone
    }
}
