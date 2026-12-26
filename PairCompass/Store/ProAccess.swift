import Foundation
import LeeoKit
import Security
import StoreKit
import WidgetKit

/// 서로나침반 Pro — one paid tier, sold as a yearly subscription or for life.
///
/// Everything the app did before Pro existed stays free: the compass, the
/// mutual moment, asking to face, the heart calendar, Siri. Pro is only ever
/// new things — first of them, seeing every time they looked your way, on the
/// home and lock screen and as a list.
///
/// Buying, restoring and reading the entitlement is LeeoKit's `LeeoStore`.
/// This file only decides what Pro is, and keeps a bought Pro from slipping away.
enum ProAccess {

    static let bundleID = "com.devkoan.PairCompass"

    static let yearlyID = "\(bundleID).pro.yearly"
    static let lifetimeID = "\(bundleID).pro"
    /// Sold in the paywall, yearly first.
    static let saleProductIDs = [yearlyID, lifetimeID]

    /// Buying this unlocks nothing for the buyer: it hands out one App Store
    /// offer code for `lifetimeID` to send on.
    /// ⚠️ Never in `saleProductIDs` — the buyer would become Pro.
    static let giftProductID = "\(bundleID).gift.pro"
    /// Pro 1년 선물 (소모성). 받는 사람은 연 구독(`yearlyID`)의 1년 무료를 App Store 오퍼 코드로 받는다.
    /// 값은 연 구독보다 20% 싸다(2026-12-15 결정). ⚠️ 이것도 `saleProductIDs` 에 넣지 않는다.
    static let yearlyGiftProductID = "\(bundleID).gift.pro.yearly"

    /// 응원 — three sizes, unlock nothing. ⚠️ Never in `saleProductIDs` either.
    static let tipProductIDs = [
        "\(bundleID).tip.small",
        "\(bundleID).tip.medium",
        "\(bundleID).tip.large",
    ]

    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    @MainActor
    static func makeStore() -> LeeoStore {
        LeeoStore(config: PairCompassSpec.paywall ?? LeeoPaywallConfig(productIDs: saleProductIDs),
                  unlockOverride: { override },
                  grandfather: { await LifetimeLatch.holds() })
    }

    // MARK: - Development

    /// `-proOverride unlock|lock` forces the answer. Debug builds are Pro unless
    /// told `lock`, so the paywall is only seen on purpose.
    static var override: Bool? {
        switch UserDefaults.standard.string(forKey: "proOverride") {
        case "unlock": return true
        case "lock": return false
        default:
            #if DEBUG
            return true
            #else
            // Pro stays shut even before the products are live. Opening it for
            // free until then would take it away again on the day they go live,
            // from people already using it. Until then the gate says "soon"
            // instead of showing a paywall nobody can pay through (`isSelling`).
            return nil
            #endif
        }
    }

    /// True once the App Store has handed over something to buy. Before that,
    /// the plan rows stay hidden and a Pro gate says it is on its way.
    @MainActor
    static func isSelling(_ store: LeeoStore) -> Bool {
        store.products.contains { saleProductIDs.contains($0.id) }
    }

    @MainActor
    static func loadProducts(_ store: LeeoStore) async {
        await store.loadProducts()
        await sync(store)
    }

    // MARK: - Keeping what was bought

    /// After every entitlement read: latch a lifetime purchase, and tell the
    /// widget until when Pro holds — forever, a subscription's renewal date, or not at all.
    @MainActor
    static func sync(_ store: LeeoStore) async {
        await store.refreshEntitlements()
        if store.purchasedProductIDs.contains(lifetimeID) { LifetimeLatch.set() }

        let until: Date?
        if store.hasPro {
            until = await subscriptionExpiry() ?? .distantFuture
        } else {
            until = nil
        }
        if SharedStore.proUntil != until {
            SharedStore.proUntil = until
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// The yearly subscription's end, when that is the only thing giving Pro.
    private static func subscriptionExpiry() async -> Date? {
        var expiry: Date?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, transaction.revocationDate == nil else { continue }
            if transaction.productID == yearlyID {
                expiry = transaction.expirationDate
            } else if transaction.productID == lifetimeID {
                return nil      // lifetime wins
            }
        }
        if LifetimeLatch.isSet { return nil }
        return expiry
    }
}

// MARK: - Features

/// What Pro opens. The raw value is the gate key.
enum ProFeature: String, CaseIterable, LeeoProFeature {
    case lookHistory = "looks.history"
    /// "I am looking your way" as a notification, sent while facing them.
    case glance = "looks.glance"
    case widget = "looks.widget"
    /// The first group is free; a second, third… is Pro.
    case moreGroups = "groups.more"
    /// What time it is where they are, under the distance.
    case partnerClock = "distance.clock"
    /// Making a promise to meet. Receiving and answering one is free.
    case meetup = "meetup.make"

    var leeoTitle: String {
        switch self {
        case .lookHistory: return String(localized: "나를 바라본 기록")
        case .glance: return String(localized: "보고 있다고 알리기")
        case .widget: return String(localized: "홈 화면 · 잠금 화면 위젯")
        case .moreGroups: return String(localized: "여러 그룹")
        case .partnerClock: return String(localized: "그곳의 지금 시각")
        case .meetup: return String(localized: "만나기 약속")
        }
    }

    var leeoDetail: String {
        switch self {
        case .lookHistory: return String(localized: "그 사람이 언제 내 쪽을 바라봤는지 하나도 놓치지 않고 모아 봐요.")
        case .glance: return String(localized: "그 사람 쪽을 향한 채 한 번 누르면, 지금 바라보고 있다고 알림이 가요.")
        case .widget: return String(localized: "앱을 열지 않아도, 그 사람이 방금 나를 바라봤는지 알 수 있어요.")
        case .moreGroups: return String(localized: "연인, 가족, 친구 그룹에 함께 들어가고 화면을 바꿔 가며 마주봐요.")
        case .partnerClock: return String(localized: "시간대가 다른 곳에 있는 사람의 지금 시각이 거리 아래에 보여요.")
        case .meetup: return String(localized: "날짜와 시간을 정해 약속을 보내요. 상대는 무료로 답할 수 있어요.")
        }
    }

    var leeoIcon: String {
        switch self {
        case .lookHistory: return "eye.fill"
        case .glance: return "paperplane.fill"
        case .widget: return "rectangle.on.rectangle"
        case .moreGroups: return "person.3.fill"
        case .partnerClock: return "clock.fill"
        case .meetup: return "calendar.badge.clock"
        }
    }

    static var gatePolicy: LeeoGatePolicy {
        LeeoGatePolicy(proOnly: Set(allCases.map(\.rawValue)))
    }
}

// MARK: - Lifetime latch

/// A lifetime purchase written to the Keychain, so it survives reinstalls,
/// offline launches and a StoreKit that has not answered yet. It is only taken
/// back when StoreKit's own history shows that purchase refunded.
enum LifetimeLatch {

    private static let account = "pro.lifetime"
    private static let service = ProAccess.bundleID

    static var isSet: Bool {
        var query = baseQuery
        query[kSecReturnData as String] = false
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func set() {
        guard !isSet else { return }
        var item = baseQuery
        item[kSecValueData as String] = Data("1".utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }

    static func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    /// The latch, checked against every transaction the App Store has for the
    /// lifetime product. No transactions at all (offline, a fresh phone) keeps it.
    static func holds() async -> Bool {
        guard isSet else { return false }
        var history: [LatchEvidence] = []
        for await result in Transaction.all {
            guard case .verified(let transaction) = result,
                  transaction.productID == ProAccess.lifetimeID else { continue }
            history.append(LatchEvidence(refunded: transaction.revocationDate != nil))
        }
        guard shouldKeep(history) else { clear(); return false }
        return true
    }

    struct LatchEvidence: Equatable { var refunded: Bool }

    /// Pure rule, tested: keep unless the App Store has the purchase and every
    /// copy of it is refunded.
    static func shouldKeep(_ history: [LatchEvidence]) -> Bool {
        history.isEmpty || history.contains { !$0.refunded }
    }

    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}
