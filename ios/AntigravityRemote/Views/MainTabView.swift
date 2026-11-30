import SwiftUI

struct MainTabView: View {
    @Environment(AntigravityAPIClient.self) private var api
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            ConversationListView(selectedTab: $selectedTab)
                .tabItem {
                    Label("项目对话", systemImage: "folder.fill.badge.person.crop")
                }
                .tag(0)

            UsageView()
                .tabItem {
                    Label("View Usage", systemImage: "chart.bar.xaxis")
                }
                .tag(1)

            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape.fill")
                }
                .tag(2)
        }
        .onAppear {
            if !api.isConfigured {
                selectedTab = 2
            }
        }
        .onChange(of: api.pendingDeepLinkConversationId) {
            if let target = api.pendingDeepLinkConversationId, !target.isEmpty {
                selectedTab = 0
            }
        }
    }
}
