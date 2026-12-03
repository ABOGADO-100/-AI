import AppIntents
import Foundation

struct OpenSTLAIntent: AppIntent {
    static var title: LocalizedStringResource = "STLAを開く"
    static var description = IntentDescription("STLAを起動して会話を開始します。")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        return .result()
    }
}

struct STLAAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenSTLAIntent(),
            phrases: [
                "STLAを開く",
                "STLAと話す"
            ],
            shortTitle: "STLAを開く",
            systemImageName: "sparkles"
        )
    }
}
