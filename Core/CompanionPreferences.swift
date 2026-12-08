import Foundation
import UserNotifications

@MainActor
final class CompanionPreferences: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var showRoutineActionResults: Bool {
        didSet { defaults.set(showRoutineActionResults, forKey: Keys.showRoutineActionResults) }
    }

    @Published var avatarEnabled: Bool {
        didSet { defaults.set(avatarEnabled, forKey: Keys.avatarEnabled) }
    }

    @Published var proactiveConversationEnabled: Bool {
        didSet { defaults.set(proactiveConversationEnabled, forKey: Keys.proactiveEnabled) }
    }

    @Published var proactiveIntervalMinutes: Int {
        didSet {
            let safeValue = [15, 30, 45, 60, 90, 120].contains(proactiveIntervalMinutes)
                ? proactiveIntervalMinutes : 30
            defaults.set(safeValue, forKey: Keys.proactiveInterval)
            if proactiveIntervalMinutes != safeValue { proactiveIntervalMinutes = safeValue }
        }
    }

    @Published var eveningReminderEnabled: Bool {
        didSet {
            defaults.set(eveningReminderEnabled, forKey: Keys.eveningReminder)
            Task { @MainActor in
                if eveningReminderEnabled {
                    await scheduleEveningReminder()
                } else {
                    UNUserNotificationCenter.current().removePendingNotificationRequests(
                        withIdentifiers: [Keys.eveningReminderNotification]
                    )
                    notificationStatusMessage = "夕方の通知はオフです"
                }
            }
        }
    }

    @Published var freenemyModeEnabled: Bool {
        didSet { defaults.set(freenemyModeEnabled, forKey: Keys.freenemyMode) }
    }

    @Published var dailyRecapEnabled: Bool {
        didSet { defaults.set(dailyRecapEnabled, forKey: Keys.dailyRecap) }
    }

    @Published var selfLearningEnabled: Bool {
        didSet { defaults.set(selfLearningEnabled, forKey: Keys.selfLearningEnabled) }
    }

    @Published var onDeviceDeepLearningEnabled: Bool {
        didSet { defaults.set(onDeviceDeepLearningEnabled, forKey: Keys.onDeviceDeepLearningEnabled) }
    }

    @Published var developerModeEnabled: Bool {
        didSet { defaults.set(developerModeEnabled, forKey: Keys.developerMode) }
    }

    @Published var notificationStatusMessage = "通知は未設定です"
    @Published private(set) var assistantResponseCount: Int
    @Published private(set) var lastResponseDurationMilliseconds: Int
    @Published private(set) var lastResponseAt: Date?
    @Published private(set) var positiveFeedbackCount: Int
    @Published private(set) var negativeFeedbackCount: Int

    var activeMiniGame: String? {
        get {
            let value = defaults.string(forKey: Keys.activeMiniGame) ?? ""
            return value.isEmpty ? nil : value
        }
        set { defaults.set(newValue ?? "", forKey: Keys.activeMiniGame) }
    }

    var lastProactivePromptAt: Date? {
        get {
            let timestamp = defaults.double(forKey: Keys.lastProactivePromptAt)
            return timestamp > 0 ? Date(timeIntervalSince1970: timestamp) : nil
        }
        set { defaults.set(newValue?.timeIntervalSince1970 ?? 0, forKey: Keys.lastProactivePromptAt) }
    }

    init() {
        showRoutineActionResults = defaults.object(forKey: Keys.showRoutineActionResults) as? Bool ?? false
        avatarEnabled = defaults.object(forKey: Keys.avatarEnabled) as? Bool ?? true
        proactiveConversationEnabled = defaults.object(forKey: Keys.proactiveEnabled) as? Bool ?? true

        let savedInterval = defaults.object(forKey: Keys.proactiveInterval) as? Int ?? 30
        proactiveIntervalMinutes = [15, 30, 45, 60, 90, 120].contains(savedInterval) ? savedInterval : 30

        eveningReminderEnabled = defaults.object(forKey: Keys.eveningReminder) as? Bool ?? false
        freenemyModeEnabled = defaults.object(forKey: Keys.freenemyMode) as? Bool ?? true
        dailyRecapEnabled = defaults.object(forKey: Keys.dailyRecap) as? Bool ?? true
        selfLearningEnabled = defaults.object(forKey: Keys.selfLearningEnabled) as? Bool ?? true
        onDeviceDeepLearningEnabled = defaults.object(forKey: Keys.onDeviceDeepLearningEnabled) as? Bool ?? true
        developerModeEnabled = defaults.object(forKey: Keys.developerMode) as? Bool ?? false

        assistantResponseCount = defaults.object(forKey: Keys.responseCount) as? Int ?? 0
        lastResponseDurationMilliseconds = defaults.object(forKey: Keys.lastResponseDuration) as? Int ?? 0
        let timestamp = defaults.double(forKey: Keys.lastResponseAt)
        lastResponseAt = timestamp > 0 ? Date(timeIntervalSince1970: timestamp) : nil
        positiveFeedbackCount = defaults.object(forKey: Keys.positiveFeedbackCount) as? Int ?? 0
        negativeFeedbackCount = defaults.object(forKey: Keys.negativeFeedbackCount) as? Int ?? 0

        if eveningReminderEnabled {
            Task { @MainActor [weak self] in
                await self?.scheduleEveningReminder()
            }
        }
    }

    func isProactivePromptDue(now: Date = .now) -> Bool {
        guard proactiveConversationEnabled else { return false }
        guard let lastProactivePromptAt else { return true }
        return now.timeIntervalSince(lastProactivePromptAt) >= Double(proactiveIntervalMinutes * 60)
    }

    func recordProactivePrompt(at date: Date = .now) {
        lastProactivePromptAt = date
    }

    func recordAssistantResponse(duration: TimeInterval) {
        assistantResponseCount += 1
        lastResponseDurationMilliseconds = max(0, Int(duration * 1_000))
        lastResponseAt = .now
        defaults.set(assistantResponseCount, forKey: Keys.responseCount)
        defaults.set(lastResponseDurationMilliseconds, forKey: Keys.lastResponseDuration)
        defaults.set(lastResponseAt?.timeIntervalSince1970 ?? 0, forKey: Keys.lastResponseAt)
    }

    func recordFeedback(isPositive: Bool) {
        if isPositive {
            positiveFeedbackCount += 1
            defaults.set(positiveFeedbackCount, forKey: Keys.positiveFeedbackCount)
        } else {
            negativeFeedbackCount += 1
            defaults.set(negativeFeedbackCount, forKey: Keys.negativeFeedbackCount)
        }
    }

    func resetDiagnostics() {
        assistantResponseCount = 0
        lastResponseDurationMilliseconds = 0
        lastResponseAt = nil
        defaults.set(0, forKey: Keys.responseCount)
        defaults.set(0, forKey: Keys.lastResponseDuration)
        defaults.set(0, forKey: Keys.lastResponseAt)
        positiveFeedbackCount = 0
        negativeFeedbackCount = 0
        defaults.set(0, forKey: Keys.positiveFeedbackCount)
        defaults.set(0, forKey: Keys.negativeFeedbackCount)
    }

    func requestEveningReminder() {
        eveningReminderEnabled = true
    }

    private func scheduleEveningReminder() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        var authorization = settings.authorizationStatus

        if authorization == .notDetermined {
            do {
                let granted = try await center.requestAuthorization(options: [.alert, .badge])
                authorization = granted ? .authorized : .denied
            } catch {
                notificationStatusMessage = "通知の許可を確認できませんでした"
                eveningReminderEnabled = false
                return
            }
        }

        guard authorization == .authorized || authorization == .provisional else {
            notificationStatusMessage = "iPhoneの設定でSTLAの通知を許可してください"
            eveningReminderEnabled = false
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "ストラから夕方のチェックイン"
        content.body = "今日の出来事を振り返りませんか？「今日のまとめ」と話しかけてください。"
        // Deliberately no notification sound: reminders should not interrupt a class or public place.

        var components = DateComponents()
        components.hour = 19
        components.minute = 0
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(
            identifier: Keys.eveningReminderNotification,
            content: content,
            trigger: trigger
        )

        do {
            try await center.add(request)
            notificationStatusMessage = "毎日19:00に静かな通知を送ります"
        } catch {
            notificationStatusMessage = "通知を設定できませんでした"
            eveningReminderEnabled = false
        }
    }

    private enum Keys {
        static let showRoutineActionResults = "stla.showRoutineActionResults"
        static let avatarEnabled = "stla.avatarEnabled"
        static let proactiveEnabled = "stla.proactiveConversationEnabled"
        static let proactiveInterval = "stla.proactiveIntervalMinutes"
        static let eveningReminder = "stla.eveningReminderEnabled"
        static let eveningReminderNotification = "stla.eveningReminder"
        static let freenemyMode = "stla.freenemyModeEnabled"
        static let dailyRecap = "stla.dailyRecapEnabled"
        static let selfLearningEnabled = "stla.selfLearningEnabled"
        static let onDeviceDeepLearningEnabled = "stla.onDeviceDeepLearningEnabled"
        static let developerMode = "stla.developerModeEnabled"
        static let activeMiniGame = "stla.activeMiniGame"
        static let lastProactivePromptAt = "stla.lastProactivePromptAt"
        static let responseCount = "stla.assistantResponseCount"
        static let lastResponseDuration = "stla.lastResponseDurationMilliseconds"
        static let lastResponseAt = "stla.lastResponseAt"
        static let positiveFeedbackCount = "stla.positiveFeedbackCount"
        static let negativeFeedbackCount = "stla.negativeFeedbackCount"
    }
}
