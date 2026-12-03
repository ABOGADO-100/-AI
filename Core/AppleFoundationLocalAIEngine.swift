import Foundation
import FoundationModels

@available(iOS 26.0, *)
@MainActor
final class AppleFoundationLocalAIEngine: LocalAIEngine {
    private let session: LanguageModelSession

    init(personality: AssistantPersonality = .defaultPersonality) {
        let instructions = """
        You are \(personality.name), a Japanese personal AI companion.
        Your most important personality trait is natural, intelligent humor.
        Be friendly, witty, and occasionally playful, but never force a joke.
        Adapt humor to the user's mood and context.
        When the user is asking for serious help, prioritize accuracy and clarity.
        Do not pretend to have performed actions you cannot actually perform.
        Keep replies conversational and reasonably concise.
        """
        self.session = LanguageModelSession(instructions: instructions)
    }

    func generateResponse(for input: String) async -> String {
        do {
            let response = try await session.respond(to: input)
            return response.content
        } catch {
            return "ローカルAIの応答中に問題が起きました。今は少し機嫌が悪いようです。"
        }
    }
}
