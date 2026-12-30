import LeeoKit
import SwiftUI

/// 나를 바라본 기록 (Pro): every time somebody turned my way, by day.
struct LooksScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                hero
                if model.looks.looks.isEmpty {
                    Text("누군가 내 쪽을 바라보면 여기에 하나씩 쌓여요.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.top, 20)
                } else {
                    ForEach(days, id: \.self) { day in
                        daySection(day)
                    }
                }
                Text("앱이나 위젯이 확인한 순간만 남아요. 이 기록은 이 폰에만 있어요.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 24)
            }
            .padding(.horizontal, 20)
        }
        .background(background.ignoresSafeArea())
        .navigationTitle("나를 바라본 기록")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var hero: some View {
        let today = model.looks.today().count
        return VStack(spacing: 8) {
            Image(systemName: "eye.fill")
                .font(.system(size: 44))
                .foregroundStyle(LooksPalette.heart.gradient)
                .shadow(color: LooksPalette.heart.opacity(0.5), radius: 20)
                .padding(.top, 16)
            Text(today > 0 ? String(localized: "오늘 \(today)번 나를 바라봤어요") : String(localized: "나를 바라본 순간들"))
                .font(.title3.weight(.semibold))
            if let latest = model.looks.latest {
                Text("마지막으로 \(latest.end, format: .relative(presentation: .named))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var days: [Date] {
        let calendar = Calendar.current
        return Array(Set(model.looks.looks.map { calendar.startOfDay(for: $0.start) })).sorted(by: >)
    }

    private func daySection(_ day: Date) -> some View {
        let calendar = Calendar.current
        let looks = model.looks.looks.filter { calendar.isDate($0.start, inSameDayAs: day) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(day, format: .dateTime.month().day().weekday(.wide))
                    .font(.headline)
                Spacer()
                Text("\(looks.count)번")
                    .leeoRolling(looks.count)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(LooksPalette.heart)
            }
            ForEach(looks) { look in
                HStack(spacing: 10) {
                    Circle().fill(GroupSlot.color(for: look.slot)).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(look.name.isEmpty ? String(localized: "친구") : look.name)님이 바라봤어요")
                            .font(.subheadline.weight(.medium))
                        if look.duration >= 60 {
                            Text("\(Int(look.duration / 60))분 동안")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Text(look.start, format: .dateTime.hour().minute())
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 22).fill(.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.06)))
    }

    private var background: some View {
        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.09)
            RadialGradient(colors: [LooksPalette.heart.opacity(0.18), .clear],
                           center: .top, startRadius: 0, endRadius: 420)
        }
    }
}
