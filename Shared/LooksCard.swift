import SwiftUI

/// What the widget shows, as one value: who last looked my way, and how often today.
/// The paywall draws the same card with made-up names, so what is sold is what you get.
struct LooksSummary: Equatable {
    var latest: LookHistory.Look?
    var todayCount: Int
    var recent: [LookHistory.Look]
    var facedDayCount: Int
    var inGroup: Bool

    init(history: LookHistory, facedDayCount: Int, inGroup: Bool, now: Date = Date()) {
        latest = history.latest
        todayCount = history.today(now).count
        recent = Array(history.looks.prefix(3))
        self.facedDayCount = facedDayCount
        self.inGroup = inGroup
    }

    /// For the paywall and widget gallery.
    static func sample(now: Date = Date()) -> LooksSummary {
        var history = LookHistory()
        let name = String(localized: "지수")
        history.note(memberID: "a", name: name, slot: 4, at: now.addingTimeInterval(-3 * 60))
        history.note(memberID: "a", name: name, slot: 4, at: now.addingTimeInterval(-2 * 3600))
        history.note(memberID: "a", name: name, slot: 4, at: now.addingTimeInterval(-5 * 3600))
        return LooksSummary(history: history, facedDayCount: 23, inGroup: true, now: now)
    }
}

/// The small card: one heart, one name, one "how long ago".
struct LooksSmallCard: View {
    let summary: LooksSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "eye.fill")
                Text("나를 바라본 순간")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            if let look = summary.latest {
                Text(look.name.isEmpty ? String(localized: "친구") : look.name)
                    .font(.headline)
                    .foregroundStyle(GroupSlot.color(for: look.slot))
                    .lineLimit(2).minimumScaleFactor(0.7)
                Text(look.end, style: .relative)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .minimumScaleFactor(0.6)
                Text("전에 나를 봤어요")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(summary.inGroup ? "아직 바라본 순간이 없어요" : "그룹에 들어가면 여기에 보여요")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            if summary.todayCount > 0 {
                Label("오늘 \(summary.todayCount)번", systemImage: "heart.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LooksPalette.heart)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// The medium card: the latest look large, the last three as a short list.
struct LooksMediumCard: View {
    let summary: LooksSummary

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            LooksSmallCard(summary: summary)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(summary.recent) { look in
                    HStack(spacing: 6) {
                        Circle().fill(GroupSlot.color(for: look.slot)).frame(width: 7, height: 7)
                        Text(look.name.isEmpty ? String(localized: "친구") : look.name)
                            .font(.caption.weight(.semibold))
                            .lineLimit(2).minimumScaleFactor(0.7)
                        Spacer(minLength: 4)
                        Text(look.start, format: .dateTime.hour().minute())
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
                if summary.facedDayCount > 0 {
                    Label("함께 마주본 날 \(summary.facedDayCount)일", systemImage: "heart.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

enum LooksPalette {
    static let heart = Color(red: 1.0, green: 0.36, blue: 0.48)
    static let background = Color(red: 0.06, green: 0.07, blue: 0.11)
}
