import SwiftUI

/// A group has four fixed seats. Everyone derives the same colour for the same
/// seat, so "파란 화살표가 지현이" is true on every phone without syncing colours.
enum GroupSlot {

    static let all = [1, 2, 3, 4]
    static let capacity = 4

    static func color(for slot: Int) -> Color {
        switch slot {
        case 1: return .orange
        case 2: return Color(red: 0.29, green: 0.66, blue: 1.00)   // 하늘
        case 3: return Color(red: 0.36, green: 0.85, blue: 0.55)   // 연두
        case 4: return Color(red: 1.00, green: 0.44, blue: 0.71)   // 분홍
        default: return .gray
        }
    }

    static func name(for slot: Int) -> String {
        switch slot {
        case 1: return "주황"
        case 2: return "파랑"
        case 3: return "초록"
        case 4: return "분홍"
        default: return "회색"
        }
    }

    static func symbol(for slot: Int) -> String {
        "\(slot).circle.fill"
    }
}
