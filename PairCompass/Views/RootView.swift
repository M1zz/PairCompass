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
                .tabItem { Label("나침반", systemImage: "location.north.circle") }

            GroupScreen()
                .tag(Tab.group)
                .tabItem { Label("그룹", systemImage: "person.3") }
        }
        .task { model.start() }
    }
}

#Preview {
    RootView()
        .environment(AppModel())
        .preferredColorScheme(.dark)
}
