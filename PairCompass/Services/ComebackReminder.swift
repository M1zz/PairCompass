import SwiftUI
import UserNotifications

/// 둘이 정한 시간에 "마주볼 시간" 을 알리는 알림 — 기기 안에서만 예약한다(서버 없음). 무료 기능이라 요금제 게이트가 없다.
/// 두 사람이 같은 시각으로 맞춰 두면 함께 울린다. 그룹에 들어가 있지 않으면 보내지 않는다.
/// 본문에는 그룹 사람 이름을 쓴다. 앱이 뒤로 갈 때 · 설정이 바뀔 때 다시 예약한다. 누르면 나침반이 열린다.
/// 앱이 앞에 있을 때 배너 · 누름 처리는 PushService(알림 센터 delegate)가 맡는다.
enum ComebackReminder {
    static let onKey = "comeback.on"
    /// 자정부터 센 분.
    static let timeKey = "comeback.minutes"
    static let defaultMinutes = 21 * 60
    private static let id = "comeback.daily"

    /// 다음에 울릴 시각.
    static func nextFire(after now: Date, minutes: Int, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: now, matching: DateComponents(hour: minutes / 60, minute: minutes % 60),
                          matchingPolicy: .nextTime)
    }

    /// 본문에 부를 이름들 — 나침반에 보이는 사람, 없으면 그룹에서 마지막으로 본 이름.
    static func names(members: [String], lastSeen: [String]) -> [String] {
        let names = (members.isEmpty ? lastSeen : members).filter { !$0.isEmpty }
        return Array(names.prefix(3))
    }

    /// 켜져 있으면 다시 예약하고, 꺼져 있으면 지운다.
    @MainActor static func refresh() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let defaults = UserDefaults.standard
        let model = AppModel.shared
        guard defaults.bool(forKey: onKey), model.isInGroup, !model.isDemoGroup else { return }
        let minutes = defaults.object(forKey: timeKey) as? Int ?? defaultMinutes

        let people = names(members: model.members.map(\.name), lastSeen: model.currentMembership?.names ?? [])
        let content = UNMutableNotificationContent()
        content.title = String(localized: "마주볼 시간이에요")
        content.body = people.isEmpty
            ? String(localized: "앱을 열고 서로 마주봐요.")
            : String(localized: "\(people.formatted(.list(type: .and)))님과 서로 마주봐요.")
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: DateComponents(hour: minutes / 60, minute: minutes % 60), repeats: true)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}

/// 설정의 스위치 하나 + 시각. 처음 켤 때 권한을 묻고, 막혀 있으면 설정 앱으로 가는 한 줄을 보인다.
struct ComebackReminderRows: View {
    let title: LocalizedStringKey
    @AppStorage(ComebackReminder.onKey) private var on = false
    @AppStorage(ComebackReminder.timeKey) private var minutes = ComebackReminder.defaultMinutes
    @State private var denied = false

    var body: some View {
        Toggle(title, isOn: $on)
            .onChange(of: on) { _, isOn in
                guard isOn else { return ComebackReminder.refresh() }
                Task {
                    let granted = (try? await UNUserNotificationCenter.current()
                        .requestAuthorization(options: [.alert, .sound])) ?? false
                    denied = !granted
                    if !granted { on = false }
                    ComebackReminder.refresh()
                }
            }
            .task {
                let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                denied = on && status == .denied
            }
        if on {
            DatePicker("시간", selection: time, displayedComponents: .hourAndMinute)
        }
        if denied {
            Button("알림이 꺼져 있어요. 설정에서 켜 주세요.") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .font(.footnote)
        }
    }

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        } set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            ComebackReminder.refresh()
        }
    }
}
