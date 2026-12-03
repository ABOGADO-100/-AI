import SwiftUI

@main
struct STLAApp: App {
    @StateObject private var assistant = AssistantViewModel()

    init() {
        SocialFeedMonitor.registerBackgroundTask()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(assistant)
                .task {
                    SocialFeedMonitor.shared.start()
                }
        }
    }
}
