import LeeoKit
import SwiftUI

/// The cards LeeoKit slides up from the bottom: a new version is out, what to
/// say to Siri, and — once the two of you have faced each other — "enjoying it?",
/// which leads happy people to a review and unhappy ones to feedback.
/// Left off while the app is driving itself for a screenshot.
private struct LeeoCards: ViewModifier {
    func body(content: Content) -> some View {
        if AppModel.isScriptedLaunch {
            content
        } else {
            content
                .leeoCelebrations(appName: PairCompassSpec.displayName)
                // 보낸 의견에 답장이 오면 앱을 열 때 알려 준다
                .leeoFeedbackReplyNotice(PairCompassSpec.self)
                .leeoSatisfactionCheck(PairCompassSpec.self)
                .modifier(ImprovementDataAsk())
        }
    }
}

@main
struct PairCompassApp: App {
    /// Only there so the notification-centre delegate and APNs registration are
    /// in place before the first scene — a poke that cold-launches the app has
    /// to land somewhere. See `PushService`.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared
    /// Pro, gifts and tips. One for the whole app, so every screen sees the same answer.
    @StateObject private var pro = ProAccess.makeStore()
    @Environment(\.scenePhase) private var scenePhase

    /// Usage counts and crash reports leave the phone only after the person turns
    /// on the switch in 그룹 ▸ 개인정보. LeeoKit's switch starts on, so this app
    /// registers it as off before anything reads it. Off means nothing is sent:
    /// not even the daily "opened" mark (→ `PairCompassSpec.sendsDailyAppOpen`).
    init() {
        UserDefaults.standard.register(defaults: [LeeoImprovementData.key: false])
        LeeoKit.bootstrap(PairCompassSpec.self)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if let productID = ReviewShotView.productID {
                    ReviewShotView(productID: productID)
                } else {
                    RootView()
                }
                #else
                RootView()
                #endif
            }
                .modifier(LeeoCards())
                .environment(model)
                .environmentObject(pro)
                .task { await ProAccess.loadProducts(pro) }
                .preferredColorScheme(.dark)
                .tint(.orange)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                model.start()
                // A code redeemed in the App Store, a refund, a renewal: read again.
                Task { await ProAccess.sync(pro) }
            case .background, .inactive:
                model.pause()
                // 마주볼 시간 알림을 지금 그룹 · 이름으로 다시 쓴다 (→ Services/ComebackReminder.swift).
                if phase == .background {
                    ComebackReminder.refresh()
                    model.ledger.scheduleNotice()
                }
            @unknown default:
                break
            }
        }
    }
}
