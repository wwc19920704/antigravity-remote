import SwiftUI

struct MainTabView: View {
    @Environment(AntigravityAPIClient.self) private var api
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            ConversationListView()
                .tabItem {
                    Label("对话", systemImage: "bubble.left.and.text.bubble.right.fill")
                }
                .tag(0)

            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape.fill")
                }
                .tag(1)
        }
        .onAppear {
            if !api.isConfigured {
                selectedTab = 1
            }
        }
    }
}
