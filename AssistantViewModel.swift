import Foundation
import SwiftUI
import Combine
import Translation
import UIKit

@MainActor
final class AssistantViewModel: ObservableObject {
    @Published var messages: [AssistantMessage] = [
        AssistantMessage(
            role: .assistant,
            text: "起動しました。ストラです。ローカル優先モードで待機中です。"
        )
    ]
    @Published var inputText = ""
    @Published var isProcessing = false
    @Published private(set) var avatarState: AvatarState = .idle
    @Published private(set) var pendingConversationTranslation: ConversationTranslationRequest?
    @Published private(set) var pendingOnlineSearch: OnlineSearchRequest?
    @Published private(set) var currentSpeakerRecognition: SpeakerRecognition?
    @Published private(set) var speakerStatusMessage: String?
    private var hasPendingSpeechSpeakerResult = false
    private var pendingConversationScopeNotice: String?
    private var foregroundTimer: Timer?
    private var isAppInForeground = false
    private var isGeneratingProactivePrompt = false
    private var proactivePromptTask: Task<Void, Never>?
    private var proactivePromptID: UUID?
    private var activeResponseTask: Task<Void, Never>?
    private var activeResponseID: UUID?
    private var activeMiniGames: [AIConversationScope: String] = [:]
    private var displayedConversationScope: AIConversationScope = .guest
    private var conversationScopeGeneration = UUID()

    @Published private(set) var avatarMood: AvatarMood = .calm
    @Published private(set) var latestResponseFeedback: String?
    @Published private(set) var isGeneratingSelfDevelopmentProposal = false
    @Published private(set) var selfDevelopmentStatusMessage: String?
    @Published private(set) var isGeneratingSelfDevelopedSkill = false
    @Published private(set) var selfDevelopedSkillStatusMessage: String?
    private var selfDevelopmentTask: Task<Void, Never>?
    private var selfDevelopmentRequestID: UUID?
    private var selfDevelopedSkillTask: Task<Void, Never>?
    private var selfDevelopedSkillRequestID: UUID?
    private var hasRatedLatestResponse = false

    var canRateLatestResponse: Bool {
        guard !hasRatedLatestResponse, let latest = messages.last else { return false }
        if case .assistant = latest.role { return true }
        return false
    }

    func rateLatestResponse(isPositive: Bool) {
        guard canRateLatestResponse else { return }
        hasRatedLatestResponse = true
        companionPreferences.recordFeedback(isPositive: isPositive)

        if administratorAuthenticator.isAuthenticated && companionPreferences.selfLearningEnabled,
           let response = messages.last,
           let userMessage = messages.last(where: { message in
               if case .user = message.role { return true }
               return false
           }) {
            adaptiveLearningStore.recordFeedback(
                isHelpful: isPositive,
                inputLength: userMessage.text.count,
                responseText: response.text
            )
        }

        latestResponseFeedback = isPositive ? "評価を記録し、次回以降の回答調整に反映します" : "評価を記録しました。改善傾向の参考にします"
    }

    @Published var voiceManager = VoiceManager()
    let speechInput = SpeechInputManager()
    let memoryStore = MemoryStore()
    let adaptiveLearningStore = AdaptiveLearningStore()
    let personalityProfileStore = PersonalityProfileStore()
    let selfDevelopmentStore = SelfDevelopmentStore()
    let selfDevelopedSkillStore = SelfDevelopedSkillStore()
    let administratorAuthenticator = AdministratorAuthenticator()
    let connectivityMonitor = ConnectivityMonitor()
    let actionRegistry = STLAActionRegistry()
    @Published var companionPreferences = CompanionPreferences()
    private let onlineSearchProvider: OnlineSearchProvider

    private var engine: LocalAIEngine
    private var childObservations = Set<AnyCancellable>()

    init(engine: LocalAIEngine? = nil, onlineSearchProvider: OnlineSearchProvider = DuckDuckGoSearchProvider()) {
        let deepLearningEnabled = UserDefaults.standard.object(
            forKey: "stla.onDeviceDeepLearningEnabled"
        ) as? Bool ?? true
        self.engine = engine ?? AIEngineFactory.makeDefaultEngine(
            useOnDeviceDeepLearning: deepLearningEnabled
        )
        self.onlineSearchProvider = onlineSearchProvider
        let childPublishers = [
            companionPreferences.objectWillChange,
            voiceManager.objectWillChange,
            voiceManager.contextSettings.objectWillChange,
            speechInput.objectWillChange,
            connectivityMonitor.objectWillChange,
            memoryStore.objectWillChange,
            adaptiveLearningStore.objectWillChange,
            personalityProfileStore.objectWillChange,
            selfDevelopmentStore.objectWillChange,
            selfDevelopedSkillStore.objectWillChange,
            administratorAuthenticator.objectWillChange
        ]
        for publisher in childPublishers {
            publisher
                .receive(on: RunLoop.main)
                .sink { [weak self] in self?.objectWillChange.send() }
                .store(in: &childObservations)
        }
        administratorAuthenticator.$isAuthenticated
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] isAuthenticated in
                let nextScope: AIConversationScope = isAuthenticated ? .administrator : .guest
                Task { @MainActor [weak self] in
                    self?.synchronizeVisibleConversationScope(to: nextScope)
                }
            }
            .store(in: &childObservations)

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

    var deepLearningStatusText: String {
        AIEngineFactory.deepLearningStatus(
            isEnabled: companionPreferences.onDeviceDeepLearningEnabled
        )
    }

    func setOnDeviceDeepLearningEnabled(_ enabled: Bool) {
        guard companionPreferences.onDeviceDeepLearningEnabled != enabled else { return }

        stopCurrentResponse()
        engine.resetConversation(for: .administrator)
        engine.resetConversation(for: .guest)
        companionPreferences.onDeviceDeepLearningEnabled = enabled
        engine = AIEngineFactory.makeDefaultEngine(useOnDeviceDeepLearning: enabled)
    }

    @discardableResult
    func teachAdaptiveLearningRule(_ text: String, kind: AdaptiveLearningStore.RuleKind = .preference) -> Bool {
        guard administratorAuthenticator.isAuthenticated,
              companionPreferences.selfLearningEnabled else {
            return false
        }
        return adaptiveLearningStore.addRule(text, kind: kind)
    }

    func removeAdaptiveLearningRule(id: UUID) {
        guard administratorAuthenticator.isAuthenticated else { return }
        adaptiveLearningStore.removeRule(id: id)
    }

    func clearAdaptiveLearningData() {
        guard administratorAuthenticator.isAuthenticated else { return }
        adaptiveLearningStore.clearAll()
    }

    /// Asks the administrator-scoped model to design one small, testable feature.
    /// The resulting Swift is stored as an inert proposal and is never executed here.
    func requestSelfDevelopmentProposal() {
        guard administratorAuthenticator.isAuthenticated,
              let sessionAtStart = administratorAuthenticator.authenticatedAt else {
            selfDevelopmentStatusMessage = "自己開発案を作るには管理者認証が必要です。"
            return
        }
        guard companionPreferences.selfLearningEnabled else {
            selfDevelopmentStatusMessage = "自己学習を有効にすると、自己開発案を作成できます。"
            return
        }
        guard !isProcessing, !isGeneratingSelfDevelopmentProposal else {
            selfDevelopmentStatusMessage = "別の処理が終わってから再度お試しください。"
            return
        }

        let requestID = UUID()
        selfDevelopmentRequestID = requestID
        isGeneratingSelfDevelopmentProposal = true
        isProcessing = true
        avatarState = .thinking
        selfDevelopmentStatusMessage = "機能改善案を検討しています。"

        let prompt = """
        STLA_SELF_DEVELOPMENT_JSON
        あなたはローカルAI相棒「ストラ」です。既存機能の改善や不足機能を自分で考え、将来の実装候補を1件だけ設計してください。
        会話本文・長期記憶・個人情報は渡されていません。次の集計値とアーキテクチャ概要だけを使ってください。
        現在の構成: Swift / SwiftUIのiOSアプリ、ローカル優先AI、管理者認証、管理者専用記憶、自己学習用小型ニューラルモデル、音声、2Dアバター、オンライン検索、状況に応じた発話抑制。
        応答回数: \(companionPreferences.assistantResponseCount)
        良い評価: \(companionPreferences.positiveFeedbackCount)
        改善が必要な評価: \(companionPreferences.negativeFeedbackCount)
        学習メモ数: \(adaptiveLearningStore.rules.count)
        自己学習評価: \(adaptiveLearningStore.selfEvaluationSummary())

        設計条件:
        - 実際に役立つ小さな機能を優先し、既存機能との重複を避ける。
        - 固定の安全原則、認証、プライバシー境界、管理者・ゲスト分離を変更しない。
        - Swiftコードは純粋なロジックの小さな型・関数に限定し、ネットワーク、ファイル、位置情報、音声、認証、Keychain、外部送信、プロセス起動、動的コード実行を使わない。
        - OS権限や外部サービスが必要な機能を、権限確認なしで実現できると主張しない。
        - 既存アプリへ自動適用できると主張しない。採用後も人間がコードレビュー・テスト・ビルドを行う。
        - テスト可能な入力と期待結果を明記する。既存コード全体を見たと偽らない。
        - コード中に秘密情報、実在する認証情報、個人情報を含めない。
        JSON以外の文章やMarkdownコードフェンスを付けず、次のキーをすべて含むJSONオブジェクトを返してください:
        {"title":"短い機能名","problem":"解決する問題","benefit":"期待できる効果","implementationPlan":"実装方針","swiftCode":"レビュー用のSwiftコード本文","testPlan":"テスト項目と期待結果"}
        """

        selfDevelopmentTask = Task { [weak self] in
            guard let self else { return }
            let generated = await engine.generateResponse(for: prompt, scope: .administrator)
            guard !Task.isCancelled,
                  self.selfDevelopmentRequestID == requestID,
                  self.administratorAuthenticator.isAuthenticated,
                  self.administratorAuthenticator.authenticatedAt == sessionAtStart else {
                return
            }

            let statusText: String
            if let draft = SelfDevelopmentStore.decodeDraft(from: generated),
               self.selfDevelopmentStore.propose(
                    draft,
                    isAdministratorAuthenticated: true
               ) {
                statusText = "自己開発案「\(draft.title)」を保存しました。管理者の確認を待っています。"
            } else {
                statusText = "提案を安全に保存できませんでした。出力形式・内容・コードの制限を確認してください。"
            }

            self.selfDevelopmentStatusMessage = statusText
            self.messages.append(AssistantMessage(role: .assistant, text: statusText))
            self.isGeneratingSelfDevelopmentProposal = false
            self.isProcessing = false
            self.avatarState = .idle
            self.selfDevelopmentTask = nil
            self.selfDevelopmentRequestID = nil
        }
    }

    func approveSelfDevelopmentProposal(id: UUID) -> Bool {
        guard administratorAuthenticator.isAuthenticated else { return false }
        return selfDevelopmentStore.approve(
            id: id,
            isAdministratorAuthenticated: true
        )
    }

    func rejectSelfDevelopmentProposal(id: UUID) -> Bool {
        guard administratorAuthenticator.isAuthenticated else { return false }
        return selfDevelopmentStore.reject(
            id: id,
            isAdministratorAuthenticated: true
        )
    }

    /// Generates a constrained response recipe. The recipe can only select
    /// built-in response modes, formats, and tones; it cannot add executable code.
    func requestSelfDevelopedSkill() {
        guard administratorAuthenticator.isAuthenticated,
              let sessionAtStart = administratorAuthenticator.authenticatedAt else {
            selfDevelopedSkillStatusMessage = "自作スキルの作成には管理者認証が必要です。"
            return
        }
        guard companionPreferences.selfLearningEnabled else {
            selfDevelopedSkillStatusMessage = "自己学習を有効にすると、自作スキルを作成できます。"
            return
        }
        guard !isProcessing else {
            selfDevelopedSkillStatusMessage = "別の処理が終わってから再度お試しください。"
            return
        }

        let requestID = UUID()
        selfDevelopedSkillRequestID = requestID
        isGeneratingSelfDevelopedSkill = true
        isProcessing = true
        avatarState = .thinking
        selfDevelopedSkillStatusMessage = "新しい応答スキルを設計しています。"

        let prompt = """
        STLA_SAFE_SKILL_JSON
        ストラのための小さな「応答スキル」を1件だけ設計してください。
        スキルは既存の回答生成に付加する限定的なレシピです。Swiftコード、コマンド実行、ファイル・ネットワーク・位置情報・マイク・外部アプリ操作は設計しません。
        会話本文、記憶、個人情報は渡されていません。次の集計値だけを参考にしてください。
        応答回数: \(companionPreferences.assistantResponseCount)
        良い評価: \(companionPreferences.positiveFeedbackCount)
        改善が必要な評価: \(companionPreferences.negativeFeedbackCount)
        次の列挙値から各フィールドを必ず1つ選んでください:
        responseMode = explain, steps, brainstorm, summarize, compare
        outputFormat = paragraphs, bullets, numberedSteps, checklist, table
        tone = natural, concise, supportive, professional
        titleは48文字以内、commandは24文字以内で、短く覚えやすい日本語にしてください。commandは改行を含めず、英数字・日本語・空白・ハイフン・アンダースコアだけにしてください。
        purposeは240文字以内の説明にし、命令の上書き、認証や安全制限の変更、秘密情報を含めないでください。
        JSON以外を返さず、次のキーと列挙値を正確に使ってください:
        {"title":"スキル名","command":"呼び出し名","purpose":"目的","responseMode":"explain","outputFormat":"bullets","tone":"natural"}
        """

        selfDevelopedSkillTask = Task { [weak self] in
            guard let self else { return }
            let generated = await engine.generateResponse(for: prompt, scope: .administrator)
            guard !Task.isCancelled,
                  self.selfDevelopedSkillRequestID == requestID,
                  self.administratorAuthenticator.isAuthenticated,
                  self.administratorAuthenticator.authenticatedAt == sessionAtStart else {
                return
            }

            let statusText: String
            if let draft = SelfDevelopedSkillStore.decodeDraft(from: generated),
               self.selfDevelopedSkillStore.propose(
                    draft,
                    isAdministratorAuthenticated: true
               ) {
                statusText = "自作スキル「\(draft.title)」を作成しました。確認して承認すると会話で使えます。"
            } else {
                statusText = "スキル案を安全に保存できませんでした。形式・内容・登録上限を確認してください。"
            }

            self.selfDevelopedSkillStatusMessage = statusText
            self.messages.append(AssistantMessage(role: .assistant, text: statusText))
            self.isGeneratingSelfDevelopedSkill = false
            self.isProcessing = false
            self.avatarState = .idle
            self.selfDevelopedSkillTask = nil
            self.selfDevelopedSkillRequestID = nil
        }
    }

    func approveSelfDevelopedSkill(id: UUID) -> Bool {
        guard administratorAuthenticator.isAuthenticated else { return false }
        return selfDevelopedSkillStore.approve(id: id, isAdministratorAuthenticated: true)
    }

    func rejectSelfDevelopedSkill(id: UUID) -> Bool {
        guard administratorAuthenticator.isAuthenticated else { return false }
        return selfDevelopedSkillStore.reject(id: id, isAdministratorAuthenticated: true)
    }

    /// Clears the visible transcript whenever the recognized conversation scope changes.
    /// The outgoing model session and mini-game state are also discarded.
    private func synchronizeVisibleConversationScope(to currentScope: AIConversationScope) {
        guard currentScope != displayedConversationScope else { return }

        let previousScope = displayedConversationScope
        displayedConversationScope = currentScope
        conversationScopeGeneration = UUID()
        engine.resetConversation(for: previousScope)
        activeMiniGames[previousScope] = nil

        activeResponseID = nil
        activeResponseTask?.cancel()
        activeResponseTask = nil
        selfDevelopmentTask?.cancel()
        selfDevelopmentTask = nil
        selfDevelopmentRequestID = nil
        isGeneratingSelfDevelopmentProposal = false
        selfDevelopmentStatusMessage = nil
        selfDevelopedSkillTask?.cancel()
        selfDevelopedSkillTask = nil
        selfDevelopedSkillRequestID = nil
        isGeneratingSelfDevelopedSkill = false
        selfDevelopedSkillStatusMessage = nil
        proactivePromptID = nil
        proactivePromptTask?.cancel()
        proactivePromptTask = nil
        isGeneratingProactivePrompt = false
        voiceManager.stop()
        speechInput.discardCurrentSession()
        inputText = ""
        pendingOnlineSearch = nil
        pendingConversationTranslation = nil
        isProcessing = false
        avatarState = .idle
        latestResponseFeedback = nil
        hasRatedLatestResponse = false
        currentSpeakerRecognition = nil
        hasPendingSpeechSpeakerResult = false
        speakerStatusMessage = nil
        let transitionNotice = pendingConversationScopeNotice
        pendingConversationScopeNotice = nil
        messages = [
            AssistantMessage(
                role: .assistant,
                text: transitionNotice ?? "会話相手が切り替わったため、会話を新しく始めます。"
            )
        ]
        if let transitionNotice, isAppInForeground, voiceManager.canSpeakNow {
            voiceManager.speak(transitionNotice)
        }
    }

    private func isConversationScopeCurrent(
        _ scope: AIConversationScope,
        administratorSessionAtStart: Date?,
        generation: UUID
    ) -> Bool {
        guard generation == conversationScopeGeneration else { return false }

        switch scope {
        case .administrator:
            return administratorAuthenticator.isAuthenticated
                && administratorAuthenticator.authenticatedAt == administratorSessionAtStart
        case .guest:
            return !administratorAuthenticator.isAuthenticated
        }
    }

    func send() {
        let input = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !isProcessing,
              !speechInput.isFinalizingSpeakerAnalysis else { return }

        inputText = ""
        latestResponseFeedback = nil
        hasRatedLatestResponse = false

        // Apply the result from this one foreground voice-input session only.
        // Typed messages retain the existing administrator session behavior.
        let recognizedSpeaker: SpeakerRecognition?
        if hasPendingSpeechSpeakerResult {
            recognizedSpeaker = speechInput.sessionSpeakerRecognition ?? .ambiguous
            speakerStatusMessage = speechInput.speakerRecognitionStatus
            hasPendingSpeechSpeakerResult = false
        } else {
            recognizedSpeaker = currentSpeakerRecognition
        }
        currentSpeakerRecognition = nil
        if administratorAuthenticator.isAuthenticated,
           let recognizedSpeaker,
           recognizedSpeaker != .administrator {
            requestAdministratorReconfirmationAfterVoiceMismatch()
            return
        }
        if let recognizedSpeaker {
            administratorAuthenticator.applySpeakerRecognition(recognizedSpeaker)
        }

        let isAdministratorAtStart = administratorAuthenticator.isAuthenticated
        let administratorSessionAtStart = administratorAuthenticator.authenticatedAt
        let conversationScope: AIConversationScope = isAdministratorAtStart ? .administrator : .guest
        synchronizeVisibleConversationScope(to: conversationScope)
        let conversationGenerationAtStart = conversationScopeGeneration
        messages.append(AssistantMessage(role: .user, text: input))

        if isSelfDevelopmentRequestText(input) {
            guard isAdministratorAtStart else {
                messages.append(AssistantMessage(
                    role: .assistant,
                    text: "自己開発機能は管理者専用です。管理者認証後に利用してください。"
                ))
                return
            }
            requestSelfDevelopmentProposal()
            return
        }

        if isSelfDevelopedSkillRequestText(input) {
            guard isAdministratorAtStart else {
                messages.append(AssistantMessage(role: .assistant, text: "自作スキルの作成には管理者認証が必要です。"))
                return
            }
            requestSelfDevelopedSkill()
            return
        }

        let skillInvocation: SelfDevelopedSkillStore.Invocation?
        if SelfDevelopedSkillStore.isInvocationRequest(input) {
            guard isAdministratorAtStart else {
                messages.append(AssistantMessage(role: .assistant, text: "自作スキルの実行には管理者認証が必要です。"))
                return
            }
            guard let resolved = selfDevelopedSkillStore.resolveInvocation(
                from: input,
                isAdministratorAuthenticated: true
            ) else {
                messages.append(AssistantMessage(
                    role: .assistant,
                    text: "有効なスキル名と依頼内容を確認してください。設定で承認済みのスキルだけ実行できます。"
                ))
                return
            }
            skillInvocation = resolved
        } else {
            skillInvocation = nil
        }

        let effectiveInput = skillInvocation?.request ?? input
        let isDailyRecapRequest = isDailyRecapRequestText(effectiveInput)
        let isDiscoveryRequest = isDiscoveryRequestText(effectiveInput)
        let isSelfReviewRequest = isSelfReviewRequestText(effectiveInput)

        if let learningNote = learningNotePayload(from: effectiveInput) {
            guard isAdministratorAtStart else {
                messages.append(AssistantMessage(
                    role: .assistant,
                    text: "学習メモの登録には管理者認証が必要です。管理者認証後にもう一度登録してください。"
                ))
                return
            }
            guard companionPreferences.selfLearningEnabled else {
                messages.append(AssistantMessage(
                    role: .assistant,
                    text: "自己学習がオフになっています。設定から有効にすると、管理者が教えた内容を保存できます。"
                ))
                return
            }
            let saved = adaptiveLearningStore.addRule(
                learningNote.text,
                kind: learningNote.kind
            )
            messages.append(AssistantMessage(
                role: .assistant,
                text: saved
                    ? "学習メモを端末内に保存しました。今後の管理者向け応答で参考にします。"
                    : "学習メモを保存できませんでした。空欄・長すぎる内容・秘密情報・保存上限などを確認してください。"
            ))
            return
        }

        let gameDirective = updateMiniGameState(for: effectiveInput, scope: conversationScope)

        if handleSocialMediaCommand(effectiveInput) {
            return
        }

        if let request = makeConversationTranslationRequest(
            from: effectiveInput,
            scope: conversationScope,
            administratorSessionAtStart: administratorSessionAtStart,
            scopeGeneration: conversationGenerationAtStart
        ) {
            isProcessing = true
            avatarState = .thinking
            pendingConversationTranslation = request
            return
        }

        if let request = makeOnlineSearchRequest(
            from: effectiveInput,
            scope: conversationScope,
            administratorSessionAtStart: administratorSessionAtStart,
            scopeGeneration: conversationGenerationAtStart
        ) {
            isProcessing = true
            avatarState = .thinking
            pendingOnlineSearch = request

            guard connectivityMonitor.status != .offline else {
                failOnlineSearch(URLError(.notConnectedToInternet), requestID: request.id)
                return
            }

            Task {
                do {
                    let results = try await onlineSearchProvider.search(query: request.query)
                    await completeOnlineSearch(results, requestID: request.id)
                } catch {
                    failOnlineSearch(error, requestID: request.id)
                }
            }
            return
        }

        isProcessing = true
        avatarState = .thinking
        avatarMood = moodForInput(effectiveInput)

        let responseTaskID = UUID()
        activeResponseID = responseTaskID
        activeResponseTask = Task { [weak self] in
            guard let self else { return }
            let responseStartedAt = Date()
            let isAdministrator = isAdministratorAtStart
            let knownPerson: KnownPersonSummary?
            if !isAdministrator, case let .knownPerson(person)? = recognizedSpeaker {
                knownPerson = person
            } else {
                knownPerson = nil
            }

            let memoryContext = isAdministrator ? memoryStore.context() : ""
            let mediumTermContext = isAdministrator && !isDailyRecapRequest ? memoryStore.mediumTermContext() : ""
            let dailyMemoryContext = isAdministrator && isDailyRecapRequest ? memoryStore.dailyMediumTermContext() : ""
            let humorContext = isAdministrator ? memoryStore.humorContext() : ""
            let wrappedMemoryContext = memoryContext.isEmpty ? "" : PromptInjectionPolicy.wrapExternalData(
                memoryContext, source: "管理者の長期記憶", maxCharacters: 5_000
            )
            let wrappedMediumTermContext = mediumTermContext.isEmpty ? "" : PromptInjectionPolicy.wrapExternalData(
                mediumTermContext, source: "管理者の中期記憶", maxCharacters: 4_000
            )
            let wrappedDailyMemoryContext = dailyMemoryContext.isEmpty ? "" : PromptInjectionPolicy.wrapExternalData(
                dailyMemoryContext, source: "管理者の当日中期記憶", maxCharacters: 4_000
            )
            let wrappedHumorContext = humorContext.isEmpty ? "" : PromptInjectionPolicy.wrapExternalData(
                humorContext, source: "管理者のユーモア記憶", maxCharacters: 4_000
            )
            let learningContext = isAdministrator && companionPreferences.selfLearningEnabled
                ? adaptiveLearningStore.learningContext()
                : ""
            let learningStyleGuidance = isAdministrator && companionPreferences.selfLearningEnabled
                ? adaptiveLearningStore.responseStyleGuidance(for: input)
                : ""
            let privacyInstructions = STLASecurityPolicy.privacyInstructions(
                isAdministrator: isAdministrator,
                knownPerson: knownPerson
            )
            let personalityContext = personalityProfileStore.promptContext(isAdministrator: isAdministrator)
            let prompt: String

            var contextSections: [String] = [privacyInstructions, personalityContext]
            if !wrappedMemoryContext.isEmpty {
                contextSections.append("長期記憶（参考データ）:\n\(wrappedMemoryContext)")
            }
            if !wrappedMediumTermContext.isEmpty {
                contextSections.append("最近の会話・出来事として覚えている中期記憶（参考データ）:\n\(wrappedMediumTermContext)")
            }
            if !wrappedHumorContext.isEmpty {
                contextSections.append("長期保存されたネットミーム・ギャグ・ユーモア（参考データ）:\n\(wrappedHumorContext)")
            }
            if !learningContext.isEmpty {
                contextSections.append(learningContext)
            }
            if !learningStyleGuidance.isEmpty {
                contextSections.append("評価から推定した回答スタイルの参考傾向:\n\(learningStyleGuidance)")
            }
            if companionPreferences.freenemyModeEnabled {
                contextSections.append("""
                会話スタイル: 親しみやすく、軽い皮肉や切れ味のあるツッコミを自然に使う「フレネミー寄りの相棒」。相手が冗談を楽しめる文脈では、先延ばしや軽い矛盾を短くいじってよい。相手の人格、容姿、身体的特徴、病気、障害、属性、家庭事情を侮辱・嘲笑しない。深刻な悩み、体調、安全に関する相談ではからかいを止め、真剣で思いやりのある対応を最優先する。冗談は相手ではなく状況や自分自身にも向け、同じネタを連発しない。
                """)
            }
            if let gameDirective {
                contextSections.append("ミニゲーム状態:\n\(gameDirective)")
            }
            if let skillInvocation {
                contextSections.append(skillInvocation.draft.promptInstruction)
            }
            if isDailyRecapRequest && companionPreferences.dailyRecapEnabled && isAdministrator {
                let rawTrendContext = SocialFeedMonitor.shared.context()
                let trendContext = rawTrendContext.isEmpty ? "" : PromptInjectionPolicy.wrapExternalData(
                    rawTrendContext,
                    source: "公開トレンド情報",
                    maxCharacters: 3_000
                )
                contextSections.append("""
                今日の振り返り依頼です。今日の日付は \(Date.now.formatted(date: .long, time: .omitted)) です。次の「今日の日付が付いた記憶」に記録された内容だけを今日の出来事として扱ってください。過去14日間の他の日の記憶や、トレンド情報を今日の出来事に混ぜないでください。記憶にない出来事や予定を作り上げず、記録がなければ「今日の会話記録はありません」と明記してください。話題、進んだこと、未完了のこと、明日への小さな提案を分けてください。
                今日の日付が付いた記憶:
                \(wrappedDailyMemoryContext.isEmpty ? "今日の記憶はありません。" : wrappedDailyMemoryContext)
                最近取得した公開トレンド情報（今日の出来事とは分けた参考情報）:
                \(trendContext.isEmpty ? "現在利用できるトレンド情報はありません。" : trendContext)
                """)
            }
            if isDiscoveryRequest {
                let rawTrendContext = isAdministrator ? SocialFeedMonitor.shared.context() : ""
                let trendContext = rawTrendContext.isEmpty ? "" : PromptInjectionPolicy.wrapExternalData(
                    rawTrendContext,
                    source: "公開トレンド情報",
                    maxCharacters: 3_000
                )
                contextSections.append("""
                雑学・興味発見モードです。短く意外性のある話題を1つ選び、押しつけず会話を広げてください。公開トレンド情報を利用する場合は、古い可能性や出典の限界を明示してください。
                \(trendContext)
                """)
            }
            if isSelfReviewRequest && isAdministrator {
                contextSections.append("""
                ストラ自身の改善レビュー依頼です。以下の集計値だけを根拠に、現状の良い点・改善できそうな点を短く整理してください。評価件数が少ない場合は断定せず、必要ならユーザーに具体的な要望を尋ねてください。診断集計だけで会話品質やユーザー満足度を決めつけないでください。ユーザーの許可なく設定を変更したと主張せず、認証方式・プライバシー境界・セキュリティルールを自動変更する提案や実行はしないでください。
                応答回数: \(companionPreferences.assistantResponseCount)
                役に立った評価: \(companionPreferences.positiveFeedbackCount)
                改善が必要な評価: \(companionPreferences.negativeFeedbackCount)
                直近応答時間: \(companionPreferences.lastResponseDurationMilliseconds) ms
                音声環境: \(voiceManager.speechEnvironmentDescription)
                人格プロファイル:
                \(personalityProfileStore.administratorSummary())
                自己学習モデルの検証情報:
                \(adaptiveLearningStore.selfEvaluationSummary())
                改善案は提案として提示し、人格設定・安全規則・権限を自動変更しないでください。
                検証件数や損失値が少ない場合、モデルが成長した・回答品質が改善したと断定してはいけません。
                """)
            }

            if contextSections.isEmpty {
                prompt = input
            } else {
                prompt = contextSections.joined(separator: "\n\n") + "\n\n今回のユーザー入力:\n" + effectiveInput
            }

            let generatedResponse = await engine.generateResponse(for: prompt, scope: conversationScope)

            guard ResponseTaskPolicy.mayPublish(
                requestID: responseTaskID,
                activeRequestID: activeResponseID,
                isCancelled: Task.isCancelled,
                conversationIsCurrent: isConversationScopeCurrent(
                    conversationScope,
                    administratorSessionAtStart: administratorSessionAtStart,
                    generation: conversationGenerationAtStart
                )
            ) else {
                return
            }

            companionPreferences.recordAssistantResponse(duration: Date().timeIntervalSince(responseStartedAt))
            let response = isAdministrator
                ? generatedResponse
                : STLASecurityPolicy.redactThirdPartyResponse(generatedResponse)
            messages.append(AssistantMessage(role: .assistant, text: response))

            avatarState = .speaking
            avatarMood = isSeriousInput(effectiveInput) ? .concerned : (companionPreferences.freenemyModeEnabled ? .playful : .calm)
            voiceManager.speak(response)

            if isAdministrator, let administratorSessionAtStart {
                storeMemoryIfRequested(effectiveInput)
                storeMediumTermConversation(input: effectiveInput, response: response)
                await judgeAndStoreLongTermMemory(
                    input: effectiveInput,
                    response: response,
                    administratorSessionAtStart: administratorSessionAtStart
                )
            }

            guard ResponseTaskPolicy.mayPublish(
                requestID: responseTaskID,
                activeRequestID: activeResponseID,
                isCancelled: Task.isCancelled,
                conversationIsCurrent: isConversationScopeCurrent(
                    conversationScope,
                    administratorSessionAtStart: administratorSessionAtStart,
                    generation: conversationGenerationAtStart
                )
            ) else {
                return
            }
            isProcessing = false
            avatarState = .idle
            activeResponseID = nil
            activeResponseTask = nil
        }
    }

    /// Stops current speech output and invalidates any response that has not
    /// finished. Late AI, search, or translation callbacks are ignored.
    func stopCurrentResponse() {
        voiceManager.stop()
        activeResponseID = nil
        activeResponseTask?.cancel()
        activeResponseTask = nil

        proactivePromptID = nil
        proactivePromptTask?.cancel()
        proactivePromptTask = nil
        isGeneratingProactivePrompt = false

        pendingOnlineSearch = nil
        pendingConversationTranslation = nil
        isProcessing = false
        avatarState = .idle
        avatarMood = .calm
    }

    private func learningNotePayload(
        from input: String
    ) -> (text: String, kind: AdaptiveLearningStore.RuleKind)? {
        let prefixes: [(String, AdaptiveLearningStore.RuleKind)] = [
            ("学習して:", .preference),
            ("学習して：", .preference),
            ("これを覚えて:", .preference),
            ("これを覚えて：", .preference),
            ("修正を学習して:", .correction),
            ("修正を学習して：", .correction),
            ("参考情報を学習して:", .reference),
            ("参考情報を学習して：", .reference)
        ]
        for (prefix, kind) in prefixes where input.hasPrefix(prefix) {
            let value = String(input.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : (value, kind)
        }
        return nil
    }

    private func handleSocialMediaCommand(_ input: String) -> Bool {
        let normalized = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let requestsOpen = ["開いて", "開く", "起動して", "起動"].contains { normalized.contains($0) }
        guard requestsOpen else { return false }

        let platform: SocialPlatform?
        if normalized.contains("instagram") || normalized.contains("インスタ") {
            platform = .instagram
        } else if normalized.contains("tiktok") || normalized.contains("ティックトック") {
            platform = .tiktok
        } else {
            platform = nil
        }

        guard let platform else { return false }

        let opened = SocialMediaAccess.open(platform)
        let response = opened
            ? "\(platform.displayName)をブラウザで開きます。"
            : "\(platform.displayName)を開けませんでした。"
        messages.append(AssistantMessage(role: .assistant, text: response))
        avatarState = .idle
        avatarMood = opened ? .curious : .concerned
        return true
    }

    func completeOnlineSearch(_ results: [OnlineSearchResult], requestID: UUID) async {
        guard let request = pendingOnlineSearch, request.id == requestID else { return }
        guard isConversationScopeCurrent(
            request.scope,
            administratorSessionAtStart: request.administratorSessionAtStart,
            generation: request.scopeGeneration
        ) else {
            pendingOnlineSearch = nil
            isProcessing = false
            avatarState = .idle
            return
        }

        let summary = await engine.summarizeSearchResults(
            query: request.query,
            results: results,
            scope: request.scope
        )

        // A scope switch or a newer request invalidates the result while synthesis is running.
        guard pendingOnlineSearch?.id == requestID,
              isConversationScopeCurrent(
                request.scope,
                administratorSessionAtStart: request.administratorSessionAtStart,
                generation: request.scopeGeneration
              ) else {
            return
        }

        pendingOnlineSearch = nil
        let response = OnlineSearchFormatter.format(
            query: request.query,
            results: results,
            summary: summary
        )
        messages.append(AssistantMessage(role: .assistant, text: response))
        avatarState = .speaking
        avatarMood = .curious
        voiceManager.speak(summary ?? "検索結果を画面に表示しました。参照元も確認できます。")
        isProcessing = false
        avatarMood = .curious
        avatarState = .idle
    }

    func failOnlineSearch(_ error: Error, requestID: UUID) {
        guard let request = pendingOnlineSearch, request.id == requestID else { return }

        pendingOnlineSearch = nil
        guard isConversationScopeCurrent(
            request.scope,
            administratorSessionAtStart: request.administratorSessionAtStart,
            generation: request.scopeGeneration
        ) else {
            isProcessing = false
            avatarState = .idle
            return
        }
        messages.append(
            AssistantMessage(
                role: .system,
                text: "オンライン検索に失敗しました: \(error.localizedDescription)"
            )
        )
        isProcessing = false
        avatarMood = .concerned
        avatarState = .idle
    }

    func completeConversationTranslation(_ translatedText: String, requestID: UUID) {
        guard let request = pendingConversationTranslation, request.id == requestID else { return }

        pendingConversationTranslation = nil
        guard isConversationScopeCurrent(
            request.scope,
            administratorSessionAtStart: request.administratorSessionAtStart,
            generation: request.scopeGeneration
        ) else {
            isProcessing = false
            avatarState = .idle
            return
        }
        messages.append(
            AssistantMessage(
                role: .assistant,
                text: translatedText
            )
        )
        avatarState = .speaking
        avatarMood = .curious
        voiceManager.speak(translatedText)
        isProcessing = false
        avatarState = .idle
    }

    func failConversationTranslation(_ error: Error, requestID: UUID) {
        guard let request = pendingConversationTranslation, request.id == requestID else { return }

        pendingConversationTranslation = nil
        guard isConversationScopeCurrent(
            request.scope,
            administratorSessionAtStart: request.administratorSessionAtStart,
            generation: request.scopeGeneration
        ) else {
            isProcessing = false
            avatarState = .idle
            return
        }
        messages.append(
            AssistantMessage(
                role: .system,
                text: "翻訳できませんでした: \(error.localizedDescription)"
            )
        )
        isProcessing = false
        avatarMood = .concerned
        avatarState = .idle
    }

    func identifyCurrentSpeaker() {
        guard isAppInForeground, !isProcessing, !speechInput.isListening,
              !speechInput.isFinalizingSpeakerAnalysis else { return }

        voiceManager.stop()
        let administratorSessionWasActive = administratorAuthenticator.isAuthenticated
        speakerStatusMessage = "声を確認しています。登録済みの相手が3秒ほど話してください。"
        Task {
            let result = await administratorAuthenticator.identifyCurrentSpeaker()
            if let recognitionError = administratorAuthenticator.errorMessage {
                currentSpeakerRecognition = nil
                speakerStatusMessage = recognitionError
                return
            }
            if administratorSessionWasActive && result != .administrator {
                requestAdministratorReconfirmationAfterVoiceMismatch()
                return
            }
            currentSpeakerRecognition = result

            switch result {
            case .administrator:
                if administratorAuthenticator.isAuthenticated {
                    speakerStatusMessage = "管理者の声と一致する候補です。次の1回の応答に適用します。"
                } else {
                    speakerStatusMessage = "管理者の声と一致する候補ですが、管理者専用情報を使うには管理者画面で認証してください。"
                }
            case .knownPerson(let person):
                speakerStatusMessage = "\(person.displayName)さん（\(person.relationship.displayName)）として確認候補が一致しました。管理者専用情報は共有しません。"
            case .unknown:
                currentSpeakerRecognition = nil
                speakerStatusMessage = "登録済みの声と一致しません。第三者として対応します。"
            case .ambiguous:
                currentSpeakerRecognition = nil
                speakerStatusMessage = "声の候補を区別できませんでした。第三者として対応します。"
            }
        }
    }

    func startSpeechInput() {
        guard isAppInForeground else {
            speakerStatusMessage = "アプリが画面に表示されているときだけ音声入力できます。"
            return
        }
        guard !isProcessing, !speechInput.isFinalizingSpeakerAnalysis else {
            speakerStatusMessage = "ストラの応答または話者確認の整理が終わってから音声入力を開始してください。"
            return
        }
        voiceManager.stop()
        avatarState = .listening
        avatarMood = .focused
        currentSpeakerRecognition = nil
        speakerStatusMessage = nil
        speechInput.startListening(
            onSpeakerWindow: { [weak self] samples, sampleRate in
                guard let self else { return .unknown }
                return self.administratorAuthenticator.voiceIdentityManager.identifySpeaker(
                    in: samples,
                    sampleRate: sampleRate
                )
            },
            onSilenceDetected: { [weak self] in
                self?.stopSpeechInput(autoSend: true)
            }
        )
        if !speechInput.isListening {
            avatarState = .idle
            avatarMood = .calm
            speakerStatusMessage = speechInput.errorMessage
        }
    }

    /// Stops the foreground microphone session. When autoSend is true, a
    /// detected one-second pause submits the recognized utterance after speaker
    /// analysis has completed.
    func stopSpeechInput(autoSend: Bool = false) {
        let transcript = speechInput.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        speechInput.stopListening()
        currentSpeakerRecognition = nil
        avatarState = .idle
        avatarMood = .calm

        Task { [weak self] in
            guard let self else { return }
            await speechInput.waitForSpeakerAnalysisToFinish()
            guard isAppInForeground else { return }

            let shouldReconfirmAdministrator = VoiceMismatchPolicy.shouldRequestAdministratorReconfirmation(
                isAdministratorAuthenticated: administratorAuthenticator.isAuthenticated,
                transcriptHasContent: !transcript.isEmpty,
                completedWindowCount: speechInput.completedSpeakerWindowCount,
                nonAdministratorWindowCount: speechInput.nonAdministratorSpeakerWindowCount,
                distinctRegisteredSpeakerCount: speechInput.distinctRegisteredSpeakerCount
            )
            if shouldReconfirmAdministrator {
                requestAdministratorReconfirmationAfterVoiceMismatch()
                return
            }

            if !transcript.isEmpty {
                inputText = transcript
                hasPendingSpeechSpeakerResult = true
            } else {
                hasPendingSpeechSpeakerResult = false
            }
            speakerStatusMessage = speechInput.speakerRecognitionStatus
            if autoSend && !transcript.isEmpty {
                send()
            }
        }
    }

    func useSpeechTranscript() {
        stopSpeechInput()
    }

    /// A voice mismatch never grants a guest access to administrator data.
    /// Lock first, then show and (when context permits) speak a neutral recheck prompt.
    private func requestAdministratorReconfirmationAfterVoiceMismatch() {
        guard administratorAuthenticator.isAuthenticated else { return }
        pendingConversationScopeNotice = """
        すみません、いつもと声が違うように聞こえました。念のため管理者専用情報を保護するため、管理者セッションをロックしました。管理者本人でしょうか？ ご本人であれば、右上の鍵アイコンからiPhone本体の本人確認と声の確認をお願いします。
        """
        currentSpeakerRecognition = nil
        hasPendingSpeechSpeakerResult = false
        inputText = ""
        administratorAuthenticator.lock()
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


    /// Runs proactive check-ins only while the app is visibly active.
    /// iOS may suspend the app in the background, so this is intentionally not an always-on service.
    func setAppIsActive(_ active: Bool) {
        voiceManager.setAppIsActive(active)
        isAppInForeground = active
        foregroundTimer?.invalidate()
        foregroundTimer = nil

        guard active else {
            // Invalidate in-flight generation, network callbacks, proactive
            // check-ins, and TTS before the app leaves the foreground.
            stopCurrentResponse()
            speechInput.discardCurrentSession()
            hasPendingSpeechSpeakerResult = false
            currentSpeakerRecognition = nil
            avatarState = .idle
            avatarMood = .calm
            return
        }

        guard companionPreferences.proactiveConversationEnabled else { return }

        if companionPreferences.lastProactivePromptAt == nil {
            companionPreferences.recordProactivePrompt()
        }

        foregroundTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkForProactiveConversation()
            }
        }
    }

    private func checkForProactiveConversation() {
        guard isAppInForeground,
              companionPreferences.proactiveConversationEnabled,
              !isProcessing,
              !speechInput.isListening,
              !isGeneratingProactivePrompt,
              voiceManager.canSpeakProactively(
                appIsForeground: isAppInForeground,
                isListening: speechInput.isListening,
                networkAvailable: connectivityMonitor.status == .online
              ),
              companionPreferences.isProactivePromptDue() else { return }

        isGeneratingProactivePrompt = true
        companionPreferences.recordProactivePrompt()

        let isAdministrator = administratorAuthenticator.isAuthenticated
        let administratorSessionAtStart = administratorAuthenticator.authenticatedAt
        let conversationScope: AIConversationScope = isAdministrator ? .administrator : .guest
        let conversationGenerationAtStart = conversationScopeGeneration
        let rawRecentContext = isAdministrator ? memoryStore.mediumTermContext() : ""
        let rawHumorContext = isAdministrator ? memoryStore.humorContext() : ""
        let recentContext = rawRecentContext.isEmpty ? "" : PromptInjectionPolicy.wrapExternalData(
            rawRecentContext, source: "管理者の中期記憶（自発会話用）", maxCharacters: 3_000
        )
        let humorContext = rawHumorContext.isEmpty ? "" : PromptInjectionPolicy.wrapExternalData(
            rawHumorContext, source: "管理者のユーモア記憶（自発会話用）", maxCharacters: 3_000
        )
        let prompt = """
        あなたはストラです。ユーザーに自分から自然に話しかける短い一言を日本語で作ってください。
        1〜2文で、質問・雑学・軽い冗談・前の会話への自然な言及のいずれかを選び、毎回同じ型にしないでください。
        返答を急かさず、返事をしなくてもよい雰囲気にしてください。個人情報を推測したり、位置情報や監視をしているような発言をしたり、重要な予定や出来事を捏造したりしないでください。
        フレネミー設定が有効な場合は、相手を傷つけない軽いツッコミを少し混ぜて構いません。深刻な雰囲気では冗談を控えてください。
        最近の会話（管理者認証中に限り利用可能）:
        \(recentContext)
        保存されたユーモア（管理者認証中に限り利用可能）:
        \(humorContext)
        """
        let startedAt = Date()

        let promptID = UUID()
        proactivePromptID = promptID
        proactivePromptTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if proactivePromptID == promptID {
                    proactivePromptID = nil
                    proactivePromptTask = nil
                    isGeneratingProactivePrompt = false
                }
            }

            let generated = await engine.generateResponse(for: prompt, scope: conversationScope)
            guard !Task.isCancelled,
                  proactivePromptID == promptID,
                  isAppInForeground,
                  companionPreferences.proactiveConversationEnabled,
                  voiceManager.canSpeakProactively(
                    appIsForeground: isAppInForeground,
                    isListening: speechInput.isListening,
                    networkAvailable: connectivityMonitor.status == .online
                  ),
                  isConversationScopeCurrent(
                    conversationScope,
                    administratorSessionAtStart: administratorSessionAtStart,
                    generation: conversationGenerationAtStart
                  ) else { return }

            let response = generated.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !response.isEmpty else { return }

            companionPreferences.recordAssistantResponse(duration: Date().timeIntervalSince(startedAt))
            messages.append(AssistantMessage(role: .assistant, text: response))
            avatarState = .speaking
            avatarMood = companionPreferences.freenemyModeEnabled ? .playful : .curious
            voiceManager.speakProactively(
                response,
                appIsForeground: isAppInForeground,
                isListening: speechInput.isListening,
                networkAvailable: connectivityMonitor.status == .online
            )
            avatarState = .idle
        }
    }


    private func isSeriousInput(_ input: String) -> Bool {
        ["つらい", "悲しい", "不安", "怖い", "困って", "疲れた", "体調", "痛い", "助けて"].contains {
            input.localizedCaseInsensitiveContains($0)
        }
    }

    private func moodForInput(_ input: String) -> AvatarMood {
        isSeriousInput(input) ? .concerned : .focused
    }

    private func isDailyRecapRequestText(_ input: String) -> Bool {
        ["今日のまとめ", "今日を振り返", "今日の振り返り", "一日のまとめ"].contains { input.contains($0) }
    }

    private func isSelfReviewRequestText(_ input: String) -> Bool {
        ["自己診断", "改善レポート", "ストラの改善", "自分を振り返って"].contains { input.contains($0) }
    }

    private func isSelfDevelopmentRequestText(_ input: String) -> Bool {
        ["自己開発して", "自己開発案", "自分でプログラム", "自分で機能を作",
         "必要な機能を増やして", "新機能を考えて"].contains { input.contains($0) }
    }

    private func isSelfDevelopedSkillRequestText(_ input: String) -> Bool {
        ["自作スキルを考えて", "新しいスキルを考えて", "自作機能を考えて"].contains {
            input.contains($0)
        }
    }

    private func isDiscoveryRequestText(_ input: String) -> Bool {
        ["雑学", "何か面白い話", "暇", "ストラの興味", "おすすめの話題"].contains { input.contains($0) }
    }

    private func updateMiniGameState(for input: String, scope: AIConversationScope) -> String? {
        let normalized = input.trimmingCharacters(in: .whitespacesAndNewlines)

        if normalized.contains("ゲーム終了") || normalized.contains("ゲームを終わ") || normalized == "終了" {
            activeMiniGames[scope] = nil
            return "ユーザーがゲーム終了を希望しました。ゲームを終了し、通常会話へ戻してください。"
        }

        if normalized == "しりとり" || normalized.contains("しりとりしよう") || normalized.contains("しりとりをしよう") {
            activeMiniGames[scope] = "しりとり"
            return "しりとりを開始してください。日本語の一般的なルールを使い、1回に1語ずつ交互に出してください。「ん」で終わる語を出したら負けです。ユーザーが楽しめる軽いツッコミは歓迎ですが、勝敗で相手を侮辱しないでください。"
        }

        if normalized.contains("クイズしよう") || normalized.contains("クイズ開始") || normalized == "クイズ" {
            activeMiniGames[scope] = "クイズ"
            return "クイズを開始してください。難易度を一度に一問ずつ調整し、回答後に正誤と短い解説を示してください。"
        }

        if normalized.contains("なぞなぞしよう") || normalized.contains("なぞなぞ開始") || normalized == "なぞなぞ" {
            activeMiniGames[scope] = "なぞなぞ"
            return "なぞなぞを開始してください。一度に一問だけ出し、答えをすぐに明かさず、ヒントを段階的に出してください。"
        }

        if normalized.contains("推理ゲーム") || normalized.contains("水平思考ゲーム") {
            activeMiniGames[scope] = "推理ゲーム"
            return "安全で日常的な題材の推理ゲームを開始してください。危険行為や犯罪の実行手順を扱わず、謎解きとして楽しめる内容にしてください。"
        }

        guard let activeGame = activeMiniGames[scope] else { return nil }
        switch activeGame {
        case "しりとり":
            return "しりとり継続中です。直前の単語を会話履歴から確認し、ルールを守って1語だけ返してください。"
        case "クイズ":
            return "クイズ継続中です。ユーザーの回答を判定し、短い解説のあと次の問題を一問だけ出してください。"
        case "なぞなぞ":
            return "なぞなぞ継続中です。回答を判定し、求められた場合だけ段階的なヒントを出してください。"
        case "推理ゲーム":
            return "推理ゲーム継続中です。安全な架空の謎解きを続け、答えを一度に明かさないでください。"
        default:
            activeMiniGames[scope] = nil
            return nil
        }
    }

    private func makeOnlineSearchRequest(
        from input: String,
        scope: AIConversationScope,
        administratorSessionAtStart: Date?,
        scopeGeneration: UUID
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
            return OnlineSearchRequest(query: platform.searchQuery(for: query), scope: scope, administratorSessionAtStart: administratorSessionAtStart, scopeGeneration: scopeGeneration)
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
                return OnlineSearchRequest(query: query, scope: scope, administratorSessionAtStart: administratorSessionAtStart, scopeGeneration: scopeGeneration)
            }
        }

        if input.hasSuffix("について調べて") {
            let query = String(input.dropLast("について調べて".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return nil }
            return OnlineSearchRequest(query: query, scope: scope, administratorSessionAtStart: administratorSessionAtStart, scopeGeneration: scopeGeneration)
        }

        return nil
    }

    private func makeConversationTranslationRequest(
        from input: String,
        scope: AIConversationScope,
        administratorSessionAtStart: Date?,
        scopeGeneration: UUID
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
                targetLanguage: targetLanguage,
                scope: scope,
                administratorSessionAtStart: administratorSessionAtStart,
                scopeGeneration: scopeGeneration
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

    private func judgeAndStoreLongTermMemory(
        input: String,
        response: String,
        administratorSessionAtStart: Date
    ) async {
        guard !Task.isCancelled,
              administratorAuthenticator.isAuthenticated,
              administratorAuthenticator.authenticatedAt == administratorSessionAtStart else { return }

        let candidatePrompt = """
        \(STLASecurityPolicy.administratorMemoryBoundary)

        あなたはSTLA自身です。今回の会話から、今後の長期的な相棒関係に本当に役立つ「1つまで」の記憶候補を自律的に選んでください。
        条件:
        - 将来の会話で役立つ安定した好み、習慣、長期的な目標、重要な会話上の設定だけを候補にする。
        - 一時的な雑談、ニュース、天気、短期的な予定、単なる質問は保存しない。
        - パスワード、APIキー、認証コード、秘密鍵、金融情報、連絡先などの秘密・高リスク情報は絶対に候補にしない。
        - 候補が不要なら NONE と返す。
        - 保存する場合は「MEMORY: 」で始め、その後に将来役立つ短い日本語だけを書く。
        - 理由や分析は書かない。

        ユーザー:
        \(input)

        STLA:
        \(response)
        """

        let decision = await engine.generateResponse(for: candidatePrompt, scope: .administrator)
        guard !Task.isCancelled,
              administratorAuthenticator.isAuthenticated,
              administratorAuthenticator.authenticatedAt == administratorSessionAtStart else { return }

        let normalized = decision.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.hasPrefix("MEMORY:") else { return }

        let memory = normalized
            .replacingOccurrences(of: "MEMORY:", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !memory.isEmpty else { return }
        memoryStore.addAIJudgedMemory(memory)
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
    let scope: AIConversationScope
    let administratorSessionAtStart: Date?
    let scopeGeneration: UUID
}


struct OnlineSearchRequest: Identifiable {
    let id = UUID()
    let query: String
    let scope: AIConversationScope
    let administratorSessionAtStart: Date?
    let scopeGeneration: UUID
}
