import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Tab.compass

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
        .alert("그룹에서 내보내졌어요",
               isPresented: Binding(get: { model.kickedNotice != nil },
                                    set: { if !$0 { model.kickedNotice = nil } })) {
            Button("확인", role: .cancel) {}
        } message: {
            Text("\(model.kickedNotice ?? "") 그룹을 만든 사람이 나를 내보냈어요. 내 위치는 그 그룹에서 지워졌어요.")
        }
        .task {
            if model.screenshotOpensGroupTab { selection = .group }
            model.start()
        }
    }
}

#Preview {
    RootView()
        .environment(AppModel())
        .preferredColorScheme(.dark)
}
