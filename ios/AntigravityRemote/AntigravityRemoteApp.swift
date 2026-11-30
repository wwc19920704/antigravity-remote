import SwiftUI

@main
struct AntigravityRemoteApp: App {
    @State private var apiClient = AntigravityAPIClient()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environment(apiClient)
        }
    }
}
