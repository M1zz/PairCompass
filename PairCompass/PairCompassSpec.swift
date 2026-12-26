import LeeoKit
import SwiftUI

/// The app's contract with LeeoKit: who to write to, where the policies live,
/// how the app earns (it does not), and what is coming next.
enum PairCompassSpec: LeeoAppSpec {

    /// Identifies the app in feedback records and mail subjects. Never localized
    /// and never changed; the name people see is the home-screen name.
    static let appName = "서로나침반"
    static let developerEmail = "leeo@kakao.com"

    /// Opinions go to the feedback hub shared by all my apps, told apart by
    /// `appIdentifier`. Group data stays in this app's own container.
    static let feedback = LeeoFeedbackConfig(containerIdentifier: "iCloud.com.Ysoup.FeedbackHub",
                                             appIdentifier: "com.devkoan.PairCompass")

    static let appStoreID: String? = "6808478977"

    /// Same pages App Store Connect points to (`docs/`, GitHub Pages). Korean
    /// lives at the root, English under `en/`. The app makes no accounts.
    static var legal: LeeoLegalConfig {
        LeeoLegalConfig(privacyURL: pageURL("privacy.html"), supportURL: pageURL("support.html"))
    }

    private static func pageURL(_ page: String) -> URL {
        let base = "https://m1zz.github.io/PairCompass/"
        let folder = Bundle.main.preferredLocalizations.first == "ko" ? "" : "en/"
        return URL(string: base + folder + page)!
    }

    /// Free, with one paid tier (서로나침반 Pro: yearly or lifetime), a gift of
    /// Pro sent as an App Store offer code, and 응원 tips. What Pro opens is
    /// `ProFeature`; everything that was free before Pro stays free.
    static let monetization = LeeoMonetization.freemiumSubscription(
        LeeoSubscriptionConfig(
            productIDs: ProAccess.saleProductIDs,
            termsURL: ProAccess.termsURL,
            gate: ProFeature.gatePolicy,
            // Gift records and the offer-code pool live in the hub's public database,
            // which this app is already entitled to for feedback.
            // ⚠️ The gift product is never in productIDs: the buyer would become Pro.
            gift: LeeoGiftConfig(productID: ProAccess.giftProductID,
                                 grantsProductID: ProAccess.lifetimeID,
                                 containerIdentifier: "iCloud.com.Ysoup.FeedbackHub",
                                 sellsGifts: true),
            // Pro 1년 선물: 받는 사람은 연 구독 1년을 받는다.
            moreGifts: [LeeoGiftConfig(productID: ProAccess.yearlyGiftProductID,
                                       grantsProductID: ProAccess.yearlyID,
                                       containerIdentifier: "iCloud.com.Ysoup.FeedbackHub",
                                       sellsGifts: true,
                                       term: .year)],
            tipJar: LeeoTipJarConfig(productIDs: ProAccess.tipProductIDs)))

    /// Usage events go to the hub — but only while the person has the switch on
    /// (`LeeoImprovementData`, off until they turn it on in this app).
    static let analytics: any LeeoAnalytics = LeeoUsageAnalytics(spec: PairCompassSpec.self)

    /// LeeoKit sends the daily "opened" mark whatever the switch says. Here consent
    /// comes first, so it follows the switch too. Read once at launch: turning the
    /// switch on starts the count from the next launch.
    static var sendsDailyAppOpen: Bool { LeeoImprovementData.isOn }

    /// 그룹 탭 ▸ 앞으로 만들 기능. An `id` is never changed once given.
    static var roadmap: [LeeoRoadmapItem] {[
        .init(id: "meetup", status: .shipped("2026.52.2"),
              title: String(localized: "만나기 약속"),
              detail: String(localized: "날짜와 시간을 정해 약속하고, 그때 함께 앱을 열어 마주봐요.")),
        .init(id: "invite.clip", status: .building,
              title: String(localized: "친구에게 링크로 마주보기 보내기"),
              detail: String(localized: "링크를 누르면 앱을 받지 않아도 바로 내 쪽 화살표가 보여요. 앱을 받으면 그 그룹으로 바로 이어져요.")),
        .init(id: "profile.photo", status: .planned,
              title: String(localized: "프로필 사진"),
              detail: String(localized: "화살표가 가리키는 쪽에 그 사람 사진이 보여요.")),
        .init(id: "reminder.daily", status: .shipped("2026.52.1"),
              title: String(localized: "약속 시간 알림"),
              detail: String(localized: "매일 정한 시간에 마주보자고 알려 줘요.")),
        .init(id: "widget.home", status: .planned,
              title: String(localized: "홈 화면 위젯"),
              detail: String(localized: "앱을 열지 않고 그 사람이 있는 쪽을 볼 수 있어요.")),
        .init(id: "looks.widget", status: .shipped("2026.50.4"),
              title: String(localized: "나를 바라본 순간 위젯"),
              detail: String(localized: "그 사람이 방금 내 쪽을 봤는지 홈 화면에서 바로 알 수 있어요.")),
        .init(id: "groups.many", status: .shipped("2026.50.4"),
              title: String(localized: "여러 그룹"),
              detail: String(localized: "연인, 가족, 친구 그룹에 함께 들어가고 화면을 바꿔 가며 마주봐요.")),
        .init(id: "watch", status: .planned,
              title: String(localized: "애플워치에서 마주보기"),
              detail: String(localized: "손목에서도 방향을 보고 함께 두근거려요.")),
        .init(id: "color.mutual", status: .shipped("2026.50.2"),
              title: String(localized: "마주본 순간 화면 색"),
              detail: String(localized: "마주보는 순간 화면이 그 사람 색으로 물들어요.")),
    ]}
}

/// 그룹 탭 ▸ 앞으로 만들 기능. "이런 기능이 있으면 좋겠어요" opens the feedback form.
struct RoadmapScreen: View {
    @State private var showsFeedback = false

    var body: some View {
        LeeoRoadmapView<PairCompassSpec>(onSuggest: { showsFeedback = true })
            .sheet(isPresented: $showsFeedback) {
                NavigationStack {
                    LeeoFeedbackView<PairCompassSpec>()
                }
            }
    }
}
