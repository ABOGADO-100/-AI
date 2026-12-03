import Foundation

protocol LocalAIEngine {
    func generateResponse(for input: String) async -> String
}

final class DemoLocalAIEngine: LocalAIEngine {
    private let personality: AssistantPersonality

    init(personality: AssistantPersonality = .defaultPersonality) {
        self.personality = personality
    }

    func generateResponse(for input: String) async -> String {
        // Phase 1: deterministic offline engine for UI and conversation testing.
        return personality.response(to: input)
    }
}
