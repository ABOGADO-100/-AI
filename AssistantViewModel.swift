import Foundation
import SwiftUI
import Translation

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
    @Published private(set) var pendingConversationTranslation: ConversationTranslationRequest?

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

        if let request = makeConversationTranslationRequest(from: input) {
            isProcessing = true
            avatarState = .thinking
            pendingConversationTranslation = request
            return
        }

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
            storeMemoryIfRequested(input)
            avatarState = .idle
        }
    }

    func completeConversationTranslation(_ translatedText: String) {
        guard pendingConversationTranslation != nil else { return }

        pendingConversationTranslation = nil
        messages.append(
            AssistantMessage(
                role: .assistant,
                text: translatedText
            )
        )
        avatarState = .speaking
        voiceManager.speak(translatedText)
        isProcessing = false
        avatarState = .idle
    }

    func failConversationTranslation(_ error: Error) {
        guard pendingConversationTranslation != nil else { return }

        pendingConversationTranslation = nil
        messages.append(
            AssistantMessage(
                role: .system,
                text: "翻訳できませんでした: (error.localizedDescription)"
            )
        )
        isProcessing = false
        avatarState = .idle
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

            if companionPreferences.showRoutineActionResults {
                messages.append(
                    AssistantMessage(
                        role: .system,
                        text: result
                    )
                )
            }
        } catch {
            messages.append(
                AssistantMessage(
                    role: .system,
                    text: error.localizedDescription
                )
            )
        }
    }

    private func makeConversationTranslationRequest(
        from input: String
    ) -> ConversationTranslationRequest? {
        let patterns: [(String, TranslationLanguage)] = [
            ("英語にして:", .english),
            ("英語に翻訳して:", .english),
            ("英語に訳して:", .english),
            ("日本語にして:", .japanese),
            ("日本語に翻訳して:", .japanese),
            ("日本語に訳して:", .japanese),
            ("中国語にして:", .chineseSimplified),
            ("中国語に翻訳して:", .chineseSimplified),
            ("韓国語にして:", .korean),
            ("韓国語に翻訳して:", .korean),
            ("スペイン語にして:", .spanish),
            ("フランス語にして:", .french),
            ("ドイツ語にして:", .german),
            ("イタリア語にして:", .italian),
            ("ポルトガル語にして:", .portuguese),
            ("ロシア語にして:", .russian),
            ("アラビア語にして:", .arabic),
            ("タイ語にして:", .thai),
            ("ベトナム語にして:", .vietnamese),
            ("インドネシア語にして:", .indonesian)
        ]

        for (prefix, targetLanguage) in patterns where input.hasPrefix(prefix) {
            let sourceText = String(input.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard !sourceText.isEmpty else { return nil }

            return ConversationTranslationRequest(
                sourceText: sourceText,
                targetLanguage: targetLanguage
            )
        }

        return nil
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


struct ConversationTranslationRequest: Identifiable {
    let id = UUID()
    let sourceText: String
    let targetLanguage: TranslationLanguage
}
