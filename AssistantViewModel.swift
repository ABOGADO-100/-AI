import Foundation
import SwiftUI
import Translation
import UIKit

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
    @Published private(set) var pendingOnlineSearch: OnlineSearchRequest?

    let voiceManager = VoiceManager()
    let speechInput = SpeechInputManager()
    let memoryStore = MemoryStore()
    let administratorAuthenticator = AdministratorAuthenticator()
    let connectivityMonitor = ConnectivityMonitor()
    let actionRegistry = STLAActionRegistry()
    let companionPreferences = CompanionPreferences()
    private let onlineSearchProvider: OnlineSearchProvider

    private let engine: LocalAIEngine

    init(engine: LocalAIEngine? = nil, onlineSearchProvider: OnlineSearchProvider = DuckDuckGoSearchProvider()) {
        self.engine = engine ?? AIEngineFactory.makeDefaultEngine()
        self.onlineSearchProvider = onlineSearchProvider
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

        if handleSocialMediaCommand(input) {
            return
        }

        if let request = makeConversationTranslationRequest(from: input) {
            isProcessing = true
            avatarState = .thinking
            pendingConversationTranslation = request
            return
        }

        if let request = makeOnlineSearchRequest(from: input) {
            isProcessing = true
            avatarState = .thinking
            pendingOnlineSearch = request

            guard connectivityMonitor.status != .offline else {
                failOnlineSearch(URLError(.notConnectedToInternet))
                return
            }

            Task {
                do {
                    let results = try await onlineSearchProvider.search(query: request.query)
                    completeOnlineSearch(results)
                } catch {
                    failOnlineSearch(error)
                }
            }
            return
        }

        isProcessing = true
        avatarState = .thinking

        Task {
            let memoryContext = memoryStore.context()
            let mediumTermContext = memoryStore.mediumTermContext()
            let humorContext = memoryStore.humorContext()
            let prompt: String

            var contextSections: [String] = []
            if !memoryContext.isEmpty {
                contextSections.append("長期記憶:\n\(memoryContext)")
            }
            if !mediumTermContext.isEmpty {
                contextSections.append("最近の会話・出来事として覚えている中期記憶:\n\(mediumTermContext)")
            }
            if !humorContext.isEmpty {
                contextSections.append("長期保存されたネットミーム・ギャグ・ユーモア:\n\(humorContext)")
            }

            if contextSections.isEmpty {
                prompt = input
            } else {
                prompt = contextSections.joined(separator: "\n\n") + "\n\n今回のユーザー入力:\n" + input
            }

            let response = await engine.generateResponse(for: prompt)
            messages.append(AssistantMessage(role: .assistant, text: response))

            avatarState = .speaking
            voiceManager.speak(response)

            isProcessing = false
            storeMemoryIfRequested(input)
            storeMediumTermConversation(input: input, response: response)
            avatarState = .idle
        }
    }

    func completeOnlineSearch(_ results: [OnlineSearchResult]) {
        guard let request = pendingOnlineSearch else { return }

        pendingOnlineSearch = nil
        let response = OnlineSearchFormatter.format(query: request.query, results: results)
        messages.append(AssistantMessage(role: .assistant, text: response))
        avatarState = .speaking
        voiceManager.speak(response)
        isProcessing = false
        avatarState = .idle
    }

    func failOnlineSearch(_ error: Error) {
        guard pendingOnlineSearch != nil else { return }

        pendingOnlineSearch = nil
        messages.append(
            AssistantMessage(
                role: .system,
                text: "オンライン検索に失敗しました: \(error.localizedDescription)"
            )
        )
        isProcessing = false
        avatarState = .idle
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
                text: "翻訳できませんでした: \(error.localizedDescription)"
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

    private func makeOnlineSearchRequest(
        from input: String
    ) -> OnlineSearchRequest? {
        let socialPrefixes: [(String, SocialPlatform)] = [
            ("TikTokで検索して:", .tiktok),
            ("TikTokで検索して：", .tiktok),
            ("TikTokで調べて:", .tiktok),
            ("TikTokで調べて：", .tiktok),
            ("Instagramで検索して:", .instagram),
            ("Instagramで検索して：", .instagram),
            ("Instagramで調べて:", .instagram),
            ("Instagramで調べて：", .instagram)
        ]

        for (prefix, platform) in socialPrefixes where input.hasPrefix(prefix) {
            let query = String(input.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return nil }
            return OnlineSearchRequest(query: platform.searchQuery(for: query))
        }

        let prefixes = [
            "検索して:",
            "検索して：",
            "調べて:",
            "調べて：",
            "検索:",
            "検索：",
            "について調べて",
            "について検索して"
        ]

        for prefix in prefixes {
            if input.hasPrefix(prefix) {
                let query = String(input.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !query.isEmpty else { return nil }
                return OnlineSearchRequest(query: query)
            }
        }

        if input.hasSuffix("について調べて") {
            let query = String(input.dropLast("について調べて".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return nil }
            return OnlineSearchRequest(query: query)
        }

        return nil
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

    private func storeMediumTermConversation(input: String, response: String) {
        let normalized = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }

        // Keep short-lived conversational material without turning every utterance
        // into permanent memory. This gives STLA material it can reuse as a joke,
        // callback, or context during the next couple of weeks.
        let inputForMemory = normalized.count > 160 ? String(normalized.prefix(160)) + "…" : normalized
        memoryStore.addMediumTerm("ユーザー: \(inputForMemory)", kind: .general)

        let responseForMemory = response.trimmingCharacters(in: .whitespacesAndNewlines)
        if !responseForMemory.isEmpty && responseForMemory.count <= 160 {
            memoryStore.addMediumTerm("STLA: \(responseForMemory)", kind: .humor)
        }
    }

    private func storeMemoryIfRequested(_ input: String) {
        if input.hasPrefix("ミーム") || input.hasPrefix("ネットミーム") || input.hasPrefix("ギャグ") || input.hasPrefix("ネタ") {
            let memory = input
                .replacingOccurrences(of: "ネットミーム", with: "")
                .replacingOccurrences(of: "ミーム", with: "")
                .replacingOccurrences(of: "ギャグ", with: "")
                .replacingOccurrences(of: "ネタ", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if !memory.isEmpty {
                memoryStore.add(memory, kind: .humor)
            }
        } else if input.hasPrefix("覚えて") || input.hasPrefix("覚えといて") {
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


struct OnlineSearchRequest: Identifiable {
    let id = UUID()
    let query: String
}
