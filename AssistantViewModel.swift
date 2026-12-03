import Foundation
import SwiftUI

@MainActor
final class AssistantViewModel: ObservableObject {
    @Published var messages: [AssistantMessage] = [
        AssistantMessage(
            role: .assistant,
            text: "起動しました。STLAです。記憶機能も搭載しました。忘れたいことはちゃんと忘れます。"
        )
    ]
    @Published var inputText = ""
    @Published var isProcessing = false
    @Published private(set) var avatarState: AvatarState = .idle

    let voiceManager = VoiceManager()
    let speechInput = SpeechInputManager()
    let memoryStore = MemoryStore()
    let administratorAuthenticator = AdministratorAuthenticator()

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
        avatarState = .thinking

        Task {
            let memoryContext = memoryStore.context()
            let prompt: String
            if memoryContext.isEmpty {
                prompt = input
            } else {
                prompt = """
                参考にできるユーザー記憶:
                \(memoryContext)

                今回のユーザー入力:
                \(input)
                """
            }

            let response = await engine.generateResponse(for: prompt)
            messages.append(AssistantMessage(role: .assistant, text: response))
            avatarState = .speaking
            voiceManager.speak(response)
            isProcessing = false

            if input.hasPrefix("覚えて") || input.hasPrefix("覚えといて") {
                let memory = input
                    .replacingOccurrences(of: "覚えといて", with: "")
                    .replacingOccurrences(of: "覚えて", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !memory.isEmpty {
                    memoryStore.add(memory)
                }
            } else if input.hasPrefix("忘れて") {
                let memory = input
                    .replacingOccurrences(of: "忘れて", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !memory.isEmpty {
                    memoryStore.forget(memory)
                }
            }

            avatarState = .idle
        }
    }

    func startSpeechInput() {
        avatarState = .listening
        speechInput.startListening()
    }

    func useSpeechTranscript() {
        let transcript = speechInput.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty else { return }

        inputText = transcript
        speechInput.stopListening()
        avatarState = .idle
        send()
    }
}
