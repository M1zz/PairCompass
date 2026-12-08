import SwiftUI

/// What the whole screen does at the moment two people face each other.
/// The heartbeat and the haptics are the same in every style; only the colour
/// changes.
enum MutualStyle: String, CaseIterable, Identifiable {
    /// The screen becomes the other person's seat colour, spreading from the dial.
    case flood
    /// Their colour comes down from the top, mine up from the bottom, and they
    /// meet at the middle of the dial.
    case meet
    /// The quiet glow the app always had.
    case none

    /// Empty until the person has chosen once; then one of the raw values.
    static let storageKey = "mutualStyle"

    /// Laid over a seat colour so white text stays readable on all four.
    static let shade = Color.black.opacity(0.35)

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flood: return String(localized: "상대 색으로 물들기")
        case .meet: return String(localized: "두 색이 만나기")
        case .none: return String(localized: "적용하지 않음")
        }
    }
}
