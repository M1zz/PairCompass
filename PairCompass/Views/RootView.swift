import LeeoKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @EnvironmentObject private var pro: LeeoStore
    @State private var selection = Tab.compass
    @State private var showsLocationNotice = false
    @Environment(\.scenePhase) private var scenePhase

    enum Tab: Hashable {
        case compass, group
    }

    var body: some View {
        TabView(selection: $selection) {
            CompassScreen(onGoToGroup: { selection = .group })
                .tag(Tab.compass)
                .tabItem { Label("마주보기", systemImage: "location.north.circle") }

            GroupScreen()
                .tag(Tab.group)
                .tabItem { Label("그룹", systemImage: "person.2") }
        }
        .onChange(of: model.autoDemoTab) { _, tab in
            withAnimation { selection = tab == 1 ? .group : .compass }
        }
        .onChange(of: model.compassRequest) { _, _ in
            selection = .compass
        }
        // A tap on the widget: its history, or the paywall when it is locked.
        .onOpenURL { url in
            guard url.scheme == WidgetLink.scheme else { return }
            selection = .compass
            model.widgetLink = WidgetLink(url: url)
        }
        // 초대 링크 — 앱이 깔려 있으면 앱 클립 대신 여기로 온다 (→ ClipInvite.swift).
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { open(ClipInvite(url: $0.webpageURL)) }
        .onChange(of: model.invitedCode) { _, code in
            if code != nil { selection = .group }
        }
        .alert("그룹에서 내보내졌어요",
               isPresented: Binding(get: { model.kickedNotice != nil },
                                    set: { if !$0 { model.kickedNotice = nil } })) {
            Button("확인", role: .cancel) {}
        } message: {
            Text("\(model.kickedNotice ?? "") 그룹을 만든 사람이 나를 내보냈어요. 내 위치는 그 그룹에서 지워졌어요.")
        }
        .alert("업데이트가 필요한 사람이 있어요",
               isPresented: Binding(get: { model.oldBuildNotice != nil },
                                    set: { if !$0 { model.oldBuildNotice = nil } })) {
            Button("업데이트 링크 보내기") { selection = .group }
            Button("나중에", role: .cancel) {}
        } message: {
            Text("\(model.oldBuildNames)님은 예전 버전의 서로나침반을 쓰고 있어요. 예전 버전에서는 멤버 이름이 서로 바뀌어 보일 수 있어요. 업데이트해 달라고 알려 주세요.")
        }
        .alert("다른 자리로 옮겼어요",
               isPresented: Binding(get: { model.seatMovedNotice != nil },
                                    set: { if !$0 { model.seatMovedNotice = nil } })) {
            Button("확인", role: .cancel) {}
        } message: {
            Text("\(model.seatMovedNotice ?? "") 그룹에서 다른 사람이 내 자리에 들어와서, 비어 있는 자리로 옮겼어요. 내 이름은 그대로고 화살표 색만 바뀌어요.")
        }
        .alert("만날 시간이에요",
               isPresented: Binding(get: { model.asksSharingToMeet != nil && !model.asksConsent },
                                    set: { if !$0 { model.asksSharingToMeet = nil } })) {
            Button("켜기") { model.setSharing(true) }
            Button("나중에", role: .cancel) {}
        } message: {
            Text("\(model.asksSharingToMeet ?? "")님과 마주보려면 방향 나누기를 켜야 해요.")
        }
        .fullScreenCover(isPresented: Binding(get: { model.asksConsent }, set: { _ in })) {
            LocationConsentScreen()
        }
        .sheet(item: Binding(get: { model.openedMeetup }, set: { model.openedMeetup = $0 })) { MeetupSheet(pair: $0) }
        // 30일에 한 번, 누구에게 위치를 제공했는지 — 알림을 못 받는 사람도 앱에서 본다.
        .sheet(isPresented: $showsLocationNotice, onDismiss: { model.ledger.markNoticed() }) {
            NavigationStack {
                ProvisionLogScreen()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("확인") { showsLocationNotice = false } } }
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard phase == .active, !model.isScripted, !model.asksConsent else { return }
            if model.push.openedLocationNotice || model.ledger.isNoticeDue() {
                model.push.openedLocationNotice = false
                showsLocationNotice = true
            }
        }
        .task {
            if model.screenshotOpensGroupTab { selection = .group }
            model.start()
            // 앱 클립에서 본 초대 — 앱을 받아 처음 열면 그 코드로 바로 들어간다.
            open(ClipInvite.takeFromClip())
        }
    }

    private func open(_ invite: ClipInvite?) {
        guard let invite else { return }
        selection = .compass
        Task { await model.open(invite, hasPro: pro.hasPro) }
    }
}

#Preview {
    RootView()
        .environment(AppModel())
        .environmentObject(ProAccess.makeStore())
        .preferredColorScheme(.dark)
}
