import LeeoKit
import SwiftUI

/// Asks once whether this phone may send the records that help fix the app. The switch in
/// 그룹 starts off, and most people never find it. "괜찮아요" is an answer too: never asked again.
struct ImprovementDataAsk: ViewModifier {
    static let askedKey = "improvementData.asked"
    private static let stageID = "improvementDataAsk"

    @AppStorage(LeeoImprovementData.key) private var sendsImprovementData = false
    @State private var asks = false

    /// From the third launch on, and only if the person has not been asked or touched the switch.
    static func shouldAsk(launchCount: Int, asked: Bool, touchedSwitch: Bool) -> Bool {
        launchCount >= 3 && !asked && !touchedSwitch
    }

    func body(content: Content) -> some View {
        content
            .alert("앱을 더 좋게 만들도록 도와주실래요?", isPresented: $asks) {
                Button("보낼게요") { sendsImprovementData = true }
                Button("괜찮아요", role: .cancel) {}
            } message: {
                Text("앱을 연 날, 앱 버전 · 기기 종류 · 언어, 오류 기록을 보내요. 위치와 이름은 들어가지 않고, 그룹 화면에서 언제든 끌 수 있어요.")
            }
            .onChange(of: asks) { _, now in if !now { LeeoPromptStage.shared.end(Self.stageID) } }
            .task { await check() }
    }

    private func check() async {
        let defaults = UserDefaults.standard
        // `object(forKey:)` also returns the registered default, so look at what was really saved.
        let saved = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) }
        guard Self.shouldAsk(launchCount: LeeoEngagement.shared.launchCount,
                             asked: defaults.bool(forKey: Self.askedKey),
                             touchedSwitch: saved?[LeeoImprovementData.key] != nil) else { return }
        // LeeoKit's own cards go first. If one showed, this waits for another launch.
        do { try await Task.sleep(for: .seconds(10)) } catch { return }
        guard LeeoPromptStage.shared.begin(Self.stageID, .ask) else { return }
        defaults.set(true, forKey: Self.askedKey)
        asks = true
    }
}
