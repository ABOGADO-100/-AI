import Foundation
import SwiftUI

@MainActor
final class AssistantViewModel: ObservableObject {
    @Published var messages: [AssistantMessage] = [
        AssistantMessage(
            role: .assistant,
            text: "起動しました。STLAです。まだ見習いですが、ユーモアだけは一人前を目指します。"
        )
    ]
    @Published var inputText = ""
    @Published var isProcessing = false

    let voiceManager = VoiceManager()
    let speechInput = SpeechInputManager()

    private let engine: LocalAIEngine

    init(engine: LocalAIEngine? = nil) {
        self.engine = engine ?? AIEngineFactory.makeDefaultEngine()
    }

    func send() {
        let input = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !isProcessing else { return }

        inputText = ""
        messages.append(AssistantMessage(role: .user, text: input))
        isProcessing = true

        Task {
            let response = await engine.generateResponse(for: input)
            messages.append(AssistantMessage(role: .assistant, text: response))
            voiceManager.speak(response)
            isProcessing = false
        }
    }

    func useSpeechTranscript() {
        let transcript = speechInput.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty else { return }

        inputText = transcript
        speechInput.stopListening()
        send()
    }
}
