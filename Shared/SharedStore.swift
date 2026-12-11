import Foundation

/// What the app and the widget both read, kept in the app group.
///
/// The app writes; the widget only reads, except for the look history, which
/// both add to (the widget fetches on its own while the app is closed, and
/// that is exactly when somebody looks my way).
enum SharedStore {

    static let appGroup = "group.com.devkoan.PairCompass"
    /// Named outright: the widget has its own bundle ID, so `iCloud.$(bundle)`
    /// would point somewhere else.
    static let cloudContainer = "iCloud.com.devkoan.PairCompass"

    static let defaults = UserDefaults(suiteName: appGroup) ?? .standard

    private enum Key {
        static let groupCode = "groupCode"
        static let memberID = "memberID"
        static let isSharing = "isSharing"
        static let proUntil = "proUntil"
        static let facedDayCount = "facedDayCount"
        static let looks = "looks"
        static let calls = "calls"
    }

    /// Empty when not in a group.
    static var groupCode: String {
        get { defaults.string(forKey: Key.groupCode) ?? "" }
        set { defaults.set(newValue, forKey: Key.groupCode) }
    }

    static var memberID: String {
        get { defaults.string(forKey: Key.memberID) ?? "" }
        set { defaults.set(newValue, forKey: Key.memberID) }
    }

    /// With sharing off the widget fetches nothing, like the app.
    static var isSharing: Bool {
        get { defaults.object(forKey: Key.isSharing) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.isSharing) }
    }

    /// Until when Pro holds: far future for lifetime, the renewal date for the
    /// yearly plan, nil without Pro. Written by the app whenever it reads the
    /// entitlement; the widget cannot ask the App Store itself.
    static var proUntil: Date? {
        get { defaults.object(forKey: Key.proUntil) as? Date }
        set { defaults.set(newValue, forKey: Key.proUntil) }
    }

    static func isPro(at now: Date = Date()) -> Bool {
        proUntil.map { $0 > now } ?? false
    }

    static var facedDayCount: Int {
        get { defaults.integer(forKey: Key.facedDayCount) }
        set { defaults.set(newValue, forKey: Key.facedDayCount) }
    }

    static var looks: LookHistory {
        get {
            defaults.data(forKey: Key.looks)
                .flatMap { try? JSONDecoder().decode(LookHistory.self, from: $0) } ?? LookHistory()
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.looks) }
    }

    /// Who called me (마주보자, 보고 있어요). Only the widget writes it.
    static var calls: CallHistory {
        get {
            defaults.data(forKey: Key.calls)
                .flatMap { try? JSONDecoder().decode(CallHistory.self, from: $0) } ?? CallHistory()
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.calls) }
    }
}
