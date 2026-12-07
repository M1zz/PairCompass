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
