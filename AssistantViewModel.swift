import Foundation
import SwiftUI

@MainActor
final class AssistantViewModel: ObservableObject {
    @Published var messages: [AssistantMessage] = [
        AssistantMessage(
            role: .assistant,
            text: "起動しました。STLAです。ローカル優先モードで待機中です。"
        )
    ]
    @Published var inputText = ""
    @Published var isProcessing = false
    @Published private(set) var avatarState: AvatarState = .idle

    let voiceManager = VoiceManager()
    let speechInput = SpeechInputManager()
    let memoryStore = MemoryStore()
    let administratorAuthenticator = AdministratorAuthenticator()
    let connectivityMonitor = ConnectivityMonitor()
    let actionRegistry = STLAActionRegistry()
    let companionPreferences = CompanionPreferences()

    private let engine: LocalAIEngine

    init(engine: LocalAIEngine? = nil) {
        self.engine = engine ?? AIEngineFactory.makeDefaultEngine()
        actionRegistry.register(OpenSettingsAction())
        actionRegistry.register(ProtectedExampleAction())
    }

    var assistantMode: AssistantMode {
        switch connectivityMonitor.status {
        case .offline:
            return .local
        case .online, .constrained:
            return .localWithOnlineFallback
        }
    }

    var networkStatusText: String {
        connectivityMonitor.status.displayName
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
                (memoryContext)

                今回のユーザー入力:
                (input)
                """
            }

            let response = await engine.generateResponse(for: prompt)
            messages.append(AssistantMessage(role: .assistant, text: response))
            avatarState = .speaking
            voiceManager.speak(response)
            isProcessing = false

            storeMemoryIfRequested(input)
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

    func execute(_ action: any STLAAction) async {
        let context = STLAActionContext(
            isAdministratorAuthenticated: administratorAuthenticator.isAuthenticated
        )

        do {
            let result = try await actionRegistry.execute(
                identifier: action.identifier,
                context: context
            )

            // 相棒感を優先し、通常の成功結果は会話へ逐一流さない。
            // 実行そのものは行い、必要な場合だけ設定で表示できる。
            if companionPreferences.showRoutineActionResults {
                messages.append(AssistantMessage(role: .system, text: result))
            }
        } catch {
            // 失敗や権限不足は、ユーザーが状況を把握できるよう短く通知する。
            messages.append(
                AssistantMessage(
                    role: .system,
                    text: error.localizedDescription
                )
            )
        }
    }

    private func storeMemoryIfRequested(_ input: String) {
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
    }
}
