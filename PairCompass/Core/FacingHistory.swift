import Foundation

/// The days two people managed to face each other, kept on this phone only.
///
/// A count of days rather than a log of moments: the point is "we keep doing
/// this", not a surveillance trail of when.
struct FacingHistory {

    private let defaults = UserDefaults.standard
    private let key = "facedDays"

    /// "2026-12-01" strings, one per day with at least one mutual moment.
    private var days: Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    var dayCount: Int { days.count }

    func didFaceToday() -> Bool {
        days.contains(Self.dayKey(for: Date()))
    }

    func record(_ date: Date = Date()) {
        var updated = days
        updated.insert(Self.dayKey(for: date))
        defaults.set(Array(updated), forKey: key)
    }

    private static func dayKey(for date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
