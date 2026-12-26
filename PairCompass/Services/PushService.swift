import CloudKit
import Observation
import UIKit
import UserNotifications

/// Everything to do with a poke arriving: permission, APNs registration, and
/// turning a tapped banner back into a `Poke`.
///
/// This is the only part of the app that runs while the app is closed, and it
/// is deliberately the smallest possible use of push — no background modes, no
/// silent wake-ups, no location in the background. CloudKit composes the alert
/// from the record's own fields and iOS displays it; the app only gets involved
/// once somebody taps.
@MainActor
@Observable
final class PushService: NSObject, UNUserNotificationCenterDelegate {

    /// A singleton because the notification-centre delegate has to be in place
    /// before the first scene exists, or a tap that cold-launches the app is
    /// delivered to nobody.
    static let shared = PushService()

    private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    /// False until the system has been asked, so nothing nags about a
    /// permission that turns out to have been granted all along.
    private(set) var hasLoadedAuthorization = false
    private(set) var isRegisteredWithAPNs = false
    private(set) var registrationError: String?

    /// A poke the user tapped, waiting to be acted on. Buffered rather than
    /// delivered straight to a callback, because on a cold launch the tap can
    /// arrive before `AppModel` exists.
    var openedPoke: Poke?

    /// The most recent poke, tapped or not — used for the in-app banner.
    private(set) var lastReceivedPoke: Poke?

    /// Set by `AppModel` so an incoming push can be read: the subscription only
    /// matches this seat, so the payload does not bother repeating it.
    var mySlot: Int = 0

    /// Called as soon as a poke is opened while the app is running.
    var onPokeOpened: (@MainActor (Poke) -> Void)?

    static let category = "POKE"
    static let meetupCategory = "MEETUP"

    /// A notification about a promise, or about its time having come.
    struct MeetupTap: Equatable {
        var groupCode: String
        var partnerID: String
        /// It is time to meet, rather than news about the promise.
        var isTime: Bool
    }

    /// Buffered like `openedPoke`, for a tap that cold-launches the app.
    var openedMeetup: MeetupTap?
    var onMeetupOpened: (@MainActor (MeetupTap) -> Void)?
    /// A promise changed while the app is open.
    var onMeetupChanged: (@MainActor () -> Void)?
    /// The monthly notice of who received my position was tapped.
    var openedLocationNotice = false

    private func meetupTap(from content: UNNotificationContent) -> MeetupTap? {
        let isTime = content.categoryIdentifier == MeetupAlarm.category
        guard isTime || content.categoryIdentifier == Self.meetupCategory else { return nil }
        let info = content.userInfo
        let fields = (CKNotification(fromRemoteNotificationDictionary: info) as? CKQueryNotification)?.recordFields
        guard let groupCode = (fields?["groupCode"] ?? info["groupCode"]) as? String else { return nil }
        return MeetupTap(groupCode: groupCode,
                         partnerID: (fields?["changedBy"] ?? info["changedBy"]) as? String ?? "",
                         isTime: isTime)
    }
    static let turnOnSharingAction = "TURN_ON_SHARING"

    var isAuthorized: Bool {
        authorizationStatus == .authorized || authorizationStatus == .provisional
    }

    /// True when a poke sent to this phone would actually arrive.
    var canReceivePokes: Bool { isAuthorized && isRegisteredWithAPNs }

    // MARK: - Setup

    /// Installs the delegate and the action button. Safe to call more than once.
    func configure() {
        UNUserNotificationCenter.current().delegate = self

        let turnOn = UNNotificationAction(identifier: Self.turnOnSharingAction,
                                          title: String(localized: "마주보러 가기"),
                                          options: [.foreground])
        let category = UNNotificationCategory(identifier: Self.category,
                                              actions: [turnOn],
                                              intentIdentifiers: [],
                                              options: [])
        UNUserNotificationCenter.current().setNotificationCategories([category])
        Task { await refreshAuthorizationStatus() }
    }

    func refreshAuthorizationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = settings.authorizationStatus
        hasLoadedAuthorization = true
        if isAuthorized { registerWithAPNs() }
    }

    /// Asks once. A refusal is not an error anywhere else in the app — the poke
    /// button simply says it cannot be received.
    @discardableResult
    func requestAuthorization() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
            await refreshAuthorizationStatus()
            return granted
        } catch {
            registrationError = error.localizedDescription
            return false
        }
    }

    /// CloudKit delivers subscription pushes over APNs, so the app has to be
    /// registered even though nothing here ever looks at the device token —
    /// the container handles the routing itself.
    func registerWithAPNs() {
        UIApplication.shared.registerForRemoteNotifications()
    }

    func didRegisterWithAPNs() {
        isRegisteredWithAPNs = true
        registrationError = nil
    }

    func didFailToRegisterWithAPNs(_ error: Error) {
        isRegisteredWithAPNs = false
        registrationError = error.localizedDescription
    }

    func clearBadge() {
        UNUserNotificationCenter.current().setBadgeCount(0)
    }

    // MARK: - Receiving

    /// Pulls a poke out of either payload shape: the one CloudKit builds from
    /// the subscription, or the one demo mode schedules locally.
    func poke(from userInfo: [AnyHashable: Any]) -> Poke? {
        if let notification = CKNotification(fromRemoteNotificationDictionary: userInfo),
           let query = notification as? CKQueryNotification,
           let fields = query.recordFields {
            return Poke(pushFields: fields, toSlot: mySlot)
        }
        // Demo mode's local notification carries the same keys, flat.
        if let groupCode = userInfo["groupCode"] as? String {
            return Poke(groupCode: groupCode,
                        fromSlot: (userInfo["fromSlot"] as? NSNumber)?.intValue ?? 0,
                        toSlot: mySlot,
                        fromName: userInfo["fromName"] as? String ?? String(localized: "친구"),
                        sentAt: Date())
        }
        return nil
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// A poke that lands while the app is already open still shows its banner —
    /// the screen may be sitting on a different tab.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async
    -> UNNotificationPresentationOptions {
        if meetupTap(from: notification.request.content) != nil {
            onMeetupChanged?()
        } else if let poke = poke(from: notification.request.content.userInfo) {
            lastReceivedPoke = poke
        }
        return [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        if content.categoryIdentifier == LocationNotice.category {
            openedLocationNotice = true
            return
        }
        if let tap = meetupTap(from: content) {
            openedMeetup = tap
            onMeetupOpened?(tap)
            clearBadge()
            return
        }
        guard let poke = poke(from: content.userInfo) else { return }
        lastReceivedPoke = poke
        openedPoke = poke
        onPokeOpened?(poke)
        clearBadge()
    }

    // MARK: - Demo

    /// Fakes an incoming poke so the whole flow — banner, sound, tap-through —
    /// can be checked in the Simulator with no CloudKit and no second phone.
    static func scheduleLocalPoke(fromName: String,
                                  fromSlot: Int,
                                  groupCode: String,
                                  after seconds: TimeInterval) async throws {
        // Unlike a real poke — which needs the *recipient's* permission, not the
        // sender's — the demo reply comes back to this same phone. Without
        // permission `add` fails, and a silently swallowed failure is how the
        // button ended up claiming "보냈어요" with nothing sent.
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            break
        default:
            throw SyncError.notificationsDenied
        }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "마주보자고 해요")
        content.body = String(localized: "\(fromName)님이 당신 쪽을 바라보고 있어요. 앱을 열고 마주봐 주세요.")
        content.sound = .default
        content.categoryIdentifier = PushService.category
        content.userInfo = ["groupCode": groupCode,
                            "fromSlot": fromSlot,
                            "fromName": fromName]

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(seconds, 1),
                                                        repeats: false)
        let request = UNNotificationRequest(identifier: UUID().uuidString,
                                            content: content,
                                            trigger: trigger)
        try await UNUserNotificationCenter.current().add(request)
    }
}

/// The only reason this app has an app delegate: APNs registration and a
/// notification-centre delegate that is in place before the first scene.
final class AppDelegate: NSObject, UIApplicationDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil)
    -> Bool {
        MainActor.assumeIsolated { PushService.shared.configure() }
        return true
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        MainActor.assumeIsolated { PushService.shared.didRegisterWithAPNs() }
    }

    /// A promise changed while the app was away: plan its alarm, or drop it.
    /// Nothing about position happens here.
    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler done: @escaping (UIBackgroundFetchResult) -> Void) {
        Task { @MainActor in
            await AppModel.shared.meetups.refresh()
            done(.newData)
        }
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        MainActor.assumeIsolated { PushService.shared.didFailToRegisterWithAPNs(error) }
    }
}
