import SwiftUI

@main
struct PairCompassApp: App {
    /// Only there so the notification-centre delegate and APNs registration are
    /// in place before the first scene — a poke that cold-launches the app has
    /// to land somewhere. See `PushService`.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(.orange)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                model.start()
            case .background, .inactive:
                model.pause()
            @unknown default:
                break
            }
        }
    }
}
