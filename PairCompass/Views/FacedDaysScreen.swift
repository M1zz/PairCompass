import SwiftUI

/// The days we faced each other, as a calendar of hearts.
///
/// More keepsake than settings page: the count sits large at the top, each
/// faced day is a filled heart, and tapping any past day fills or empties it,
/// so days the app missed — before it counted, or while we could not find
/// each other — can be put back by hand.
struct FacedDaysScreen: View {
    @Environment(AppModel.self) private var model
    @State private var days: Set<String> = []
    /// How many months before the first faced one to show, for adding older days.
    @State private var extraMonths = 0
    @State private var popped: String?

    private let calendar = Calendar.current
    private let heart = Color(red: 1.0, green: 0.36, blue: 0.48)

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                hero

                Text("빠진 날을 누르면 하트가 채워져요.\n이 기록은 이 폰에만 남아요.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                // Newest first: this month sits right under the count.
                ForEach(months.reversed(), id: \.self) { month in
                    MonthHearts(month: month,
                                days: days,
                                popped: popped,
                                heart: heart,
                                toggle: toggle)
                }

                Button {
                    withAnimation(.easeInOut) { extraMonths += 1 }
                } label: {
                    Label("이전 달 보기", systemImage: "chevron.down")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .padding(.bottom, 24)
            }
            .padding(.horizontal, 20)
        }
        .onAppear { days = model.facedDays }
        .background(background.ignoresSafeArea())
        .navigationTitle("함께 마주본 날")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.impact(weight: .light), trigger: days)
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(spacing: 10) {
            ZStack {
                Image(systemName: "heart.fill")
                    .font(.system(size: 120))
                    .foregroundStyle(heart.gradient)
                    .shadow(color: heart.opacity(0.5), radius: 30)
                Text("\(days.count)")
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .offset(y: -4)
            }
            .animation(.spring(duration: 0.4), value: days.count)
            .padding(.top, 12)

            Text("우리가 마주본 날")
                .font(.title3.weight(.semibold))

            if let first = firstDay {
                let since = (calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: Date())).day ?? 0) + 1
                Text("\(first, format: .dateTime.year().month().day())에 처음 마주보고 \(since)일째")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("서로 마주보면 여기에 하트가 하나씩 생겨요")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
    }

    private var background: some View {
        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.09)
            RadialGradient(colors: [heart.opacity(0.22), .clear],
                           center: .top, startRadius: 0, endRadius: 420)
        }
    }

    // MARK: - Data

    private var firstDay: Date? {
        days.compactMap(Self.date(from:)).min()
    }

    /// First day of each month on screen, oldest first, ending this month.
    private var months: [Date] {
        let thisMonth = Self.monthStart(Date(), calendar)
        let start = firstDay.map { Self.monthStart($0, calendar) } ?? thisMonth
        let first = calendar.date(byAdding: .month, value: -extraMonths, to: min(start, thisMonth)) ?? thisMonth
        var result: [Date] = []
        var cursor = first
        while cursor <= thisMonth {
            result.append(cursor)
            guard let next = calendar.date(byAdding: .month, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    private func toggle(_ key: String) {
        withAnimation(.spring(duration: 0.35, bounce: 0.5)) {
            if days.contains(key) {
                days.remove(key)
                popped = nil
            } else {
                days.insert(key)
                popped = key
            }
        }
        model.facedDays = days
    }

    static func monthStart(_ date: Date, _ calendar: Calendar) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    static func date(from key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

/// One month: a title, the weekdays, and a heart or a number for every day.
private struct MonthHearts: View {
    let month: Date
    let days: Set<String>
    let popped: String?
    let heart: Color
    let toggle: (String) -> Void

    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        let count = dates.filter { days.contains(FacingHistory.dayKey(for: $0)) }.count
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(month, format: .dateTime.year().month(.wide))
                    .font(.headline)
                Spacer()
                if count > 0 {
                    Label("\(count)일", systemImage: "heart.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(heart)
                }
            }

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.tertiary)
                }
                ForEach(0..<leadingBlanks, id: \.self) { _ in Color.clear.frame(height: 40) }
                ForEach(dates, id: \.self) { date in
                    cell(date)
                }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 24).fill(.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.06)))
    }

    @ViewBuilder
    private func cell(_ date: Date) -> some View {
        let key = FacingHistory.dayKey(for: date)
        let isFaced = days.contains(key)
        let isFuture = date > Date()
        let isToday = calendar.isDateInToday(date)
        let day = calendar.component(.day, from: date)

        Button { toggle(key) } label: {
            ZStack {
                if isFaced {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(heart.gradient)
                        .shadow(color: heart.opacity(0.45), radius: 6)
                        .scaleEffect(popped == key ? 1.12 : 1)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                } else if isToday {
                    Circle().strokeBorder(heart.opacity(0.6), lineWidth: 1.5)
                        .frame(width: 34, height: 34)
                }
                Text("\(day)")
                    .font(.system(size: 13, weight: isFaced ? .bold : .regular, design: .rounded))
                    .foregroundStyle(isFaced ? AnyShapeStyle(.white) : AnyShapeStyle(isFuture ? .quaternary : .secondary))
                    .offset(y: isFaced ? -2 : 0)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
        .accessibilityLabel(Text(date, format: .dateTime.month().day()))
        .accessibilityAddTraits(isFaced ? .isSelected : [])
        .accessibilityHint("두 번 탭하면 마주본 날에 더하거나 빼요")
    }

    private var dates: [Date] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        return range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
    }

    private var leadingBlanks: Int {
        (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }
}
