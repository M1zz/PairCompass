import LeeoKit
import SwiftUI

extension ProFeature: Identifiable {
    var id: String { rawValue }
}

extension View {
    /// The one paywall: whichever Pro thing was tapped leads, the others follow,
    /// each drawn as it really looks. A purchase is read back into the app's store.
    func proPaywall(_ lead: Binding<ProFeature?>, store: LeeoStore) -> some View {
        sheet(item: lead) { feature in
            ProGate(feature: feature, store: store)
        }
    }
}

/// The paywall once there is something to buy; until then, a plain "soon".
struct ProGate: View {
    let feature: ProFeature
    @ObservedObject var store: LeeoStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if ProAccess.isSelling(store) {
            LeeoPaywallView<PairCompassSpec>(leadFeature: feature,
                                             showcases: ProShowcase.all(leading: feature),
                                             onPurchased: { Task { await ProAccess.sync(store) } })
        } else {
            VStack(spacing: 16) {
                Image(systemName: "crown.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.orange)
                Text("서로나침반 Pro를 준비하고 있어요")
                    .font(.title3.weight(.bold))
                Text("곧 열려요. 지금 쓰는 기능은 그대로 무료예요.")
                    .foregroundStyle(.secondary)
                Button("확인") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 8)
            }
            .multilineTextAlignment(.center)
            .padding(32)
            .presentationDetents([.medium])
            // Maybe the store was only slow: try once more while this is open.
            .task { await ProAccess.loadProducts(store) }
        }
    }
}

enum ProShowcase {
    static func all(leading lead: ProFeature) -> [LeeoShowcase] {
        let order = [lead] + ProFeature.allCases.filter { $0 != lead }
        return order.map(showcase)
    }

    private static func showcase(_ feature: ProFeature) -> LeeoShowcase {
        LeeoShowcase(id: feature.rawValue, title: feature.leeoTitle, detail: feature.leeoDetail) {
            art(feature)
        }
    }

    @ViewBuilder
    private static func art(_ feature: ProFeature) -> some View {
        switch feature {
        case .widget:
            HStack(spacing: 14) {
                LooksSmallCard(summary: .sample())
                    .padding(14)
                    .frame(width: 150, height: 150)
                    .background(RoundedRectangle(cornerRadius: 26).fill(LooksPalette.background))
                VStack(spacing: 10) {
                    lockScreenLine
                    lockScreenLine.opacity(0.5)
                }
                .frame(width: 140)
            }
            .environment(\.colorScheme, .dark)
        case .lookHistory:
            VStack(spacing: 8) {
                ForEach(LooksSummary.sample().recent) { look in
                    HStack {
                        Circle().fill(GroupSlot.color(for: look.slot)).frame(width: 10, height: 10)
                        Text("\(look.name)님이 나를 바라봤어요").font(.subheadline.weight(.medium))
                        Spacer()
                        Text(look.start, format: .dateTime.hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.08)))
                }
            }
            .frame(maxWidth: 300)
            .environment(\.colorScheme, .dark)
        case .glance:
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "app.fill").font(.title2).foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("지금 당신을 보고 있어요").font(.subheadline.weight(.semibold))
                        Text("지수님이 지금 당신 쪽을 바라보고 있어요.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                .frame(width: 300)
                .background(RoundedRectangle(cornerRadius: 20).fill(.white.opacity(0.12)))
            }
            .environment(\.colorScheme, .dark)
        case .moreGroups:
            VStack(spacing: 10) {
                groupChip(String(localized: "지수"), slot: 4, selected: true)
                groupChip(String(localized: "엄마 · 아빠"), slot: 2, selected: false)
                groupChip(String(localized: "민준 · 서연 · 하린"), slot: 3, selected: false)
            }
            .environment(\.colorScheme, .dark)
        case .meetup:
            VStack(spacing: 10) {
                meetupCard(String(localized: "지수"), slot: 4, state: .agreed)
                meetupCard(String(localized: "엄마"), slot: 2, state: .pending)
            }
            .environment(\.colorScheme, .dark)
        case .partnerClock:
            VStack(spacing: 10) {
                Text(Geo.formattedDistance(8_800_000))
                    .font(.system(.title, design: .rounded).weight(.semibold))
                // A fixed moment, so the picture does not change while it is looked at.
                Text("그곳은 지금 \(Date(timeIntervalSince1970: 1_766_535_600).formatted(date: .omitted, time: .shortened))")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .environment(\.colorScheme, .dark)
        }
    }

    /// Tomorrow's promise, as the 그룹 탭 shows it.
    private static func meetupCard(_ name: String, slot: Int, state: Meetup.State) -> some View {
        let person = Meetup.Person(memberID: "", name: name, slot: slot)
        let meetup = Meetup(groupCode: "", from: person, to: person, meetAt: Meetup.suggested(),
                            state: state, changedBy: "", changedAt: .now)
        return HStack(spacing: 10) {
            Circle().fill(GroupSlot.color(for: slot)).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).fontWeight(.semibold)
                Text(verbatim: meetup.when).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            MeetupStateLabel(meetup: meetup)
        }
        .padding(14)
        .frame(width: 310)
        .background(RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.1)))
    }

    private static var lockScreenLine: some View {
        HStack(spacing: 6) {
            Image(systemName: "eye.fill")
            Text("지수 · 3분 전").lineLimit(2).minimumScaleFactor(0.7)
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Capsule().fill(.white.opacity(0.15)))
    }

    private static func groupChip(_ title: String, slot: Int, selected: Bool) -> some View {
        HStack(spacing: 8) {
            Circle().fill(GroupSlot.color(for: slot)).frame(width: 10, height: 10)
            Text(title).font(.subheadline.weight(selected ? .semibold : .regular))
            Spacer()
            if selected { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(width: 260)
        .background(Capsule().fill(.white.opacity(selected ? 0.16 : 0.07)))
    }
}

// MARK: - 회원 카드 화면에 넘길 지금 요금제 (→ LeeoPlanLink)

extension LeeoPlan {
    static var pairCompassPro: LeeoPlan {
        LeeoPlan(id: "pro", name: "Pro", features: ProFeature.allCases.map { .init($0) })
    }
}
