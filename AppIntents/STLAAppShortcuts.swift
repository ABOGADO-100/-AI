import AppIntents
import Foundation

struct OpenSTLAIntent: AppIntent {
    static var title: LocalizedStringResource = "\(.applicationName)を開く"
    static var description = IntentDescription("STLAを起動して会話を開始します。")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        return .result()
    }
}

struct STLAStartDailyRecapIntent: AppIntent {
    static var title: LocalizedStringResource = "\(.applicationName)に今日のまとめを頼む"
    static var description = IntentDescription("STLAを開いて、今日の振り返りを開始します。")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set("今日のまとめ", forKey: "stla.pendingShortcutPrompt")
        return .result()
    }
}

struct STLAStartQuizIntent: AppIntent {
    static var title: LocalizedStringResource = "\(.applicationName)とクイズを始める"
    static var description = IntentDescription("STLAを開いて、短いクイズを開始します。")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set("クイズ開始", forKey: "stla.pendingShortcutPrompt")
        return .result()
    }
}

struct STLAStartShiritoriIntent: AppIntent {
    static var title: LocalizedStringResource = "\(.applicationName)としりとりを始める"
    static var description = IntentDescription("STLAを開いて、しりとりを開始します。")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set("しりとりしよう", forKey: "stla.pendingShortcutPrompt")
        return .result()
    }
}

struct STLAAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenSTLAIntent(),
            phrases: [
                "\(.applicationName)を開く",
                "\(.applicationName)と話す"
            ],
            shortTitle: "\(.applicationName)を開く",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: STLAStartDailyRecapIntent(),
            phrases: ["\(.applicationName)に今日のまとめを頼む"],
            shortTitle: "今日のまとめ",
            systemImageName: "calendar"
        )
        AppShortcut(
            intent: STLAStartQuizIntent(),
            phrases: ["\(.applicationName)とクイズを始める"],
            shortTitle: "クイズ",
            systemImageName: "questionmark.circle"
        )
        AppShortcut(
            intent: STLAStartShiritoriIntent(),
            phrases: ["\(.applicationName)としりとりを始める"],
            shortTitle: "しりとり",
            systemImageName: "character.book.closed"
        )
    }
}
