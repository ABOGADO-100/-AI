import Foundation

@MainActor
protocol LocalAIEngine {
    func generateResponse(for input: String) async -> String
}

@MainActor
final class DemoLocalAIEngine: LocalAIEngine {
    private let personality: AssistantPersonality

    init(personality: AssistantPersonality = .defaultPersonality) {
        self.personality = personality
    }

    func generateResponse(for input: String) async -> String {
        return personality.response(to: input)
    }
}
