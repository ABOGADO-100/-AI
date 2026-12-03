import SwiftUI

@main
struct STLAApp: App {
    @StateObject private var assistant = AssistantViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(assistant)
        }
    }
}
