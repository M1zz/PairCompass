import LeeoKit
import SwiftUI

/// The cards LeeoKit slides up from the bottom: a new version is out, what to
/// say to Siri. Left off while the app is driving itself for a screenshot.
private struct LeeoCards: ViewModifier {
    func body(content: Content) -> some View {
        if AppModel.isScriptedLaunch {
            content
        } else {
            content.leeoCelebrations(appName: PairCompassSpec.displayName)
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
    @Environment(\.scenePhase) private var scenePhase

    /// Crash reports stay off: the privacy policy promises no analytics, and
    /// with no analytics sink in the Spec no usage numbers leave the phone either.
    init() { LeeoKit.bootstrap(PairCompassSpec.self, diagnostics: false) }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(LeeoCards())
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
