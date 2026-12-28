import SwiftUI
import Translation
import MapKit

struct ContentView: View {
    @EnvironmentObject private var assistant: AssistantViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingSettings = false
    @State private var showingAdmin = false
    @State private var showingTranslation = false
    @State private var showingLocationSafety = false
    @FocusState private var isComposerFocused: Bool
    @State private var conversationTranslationConfiguration = TranslationSession.Configuration(
        source: nil,
        target: Locale.Language(identifier: "ja"),
    )

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if assistant.companionPreferences.avatarEnabled {
                    AnimatedAvatarCharacterView(state: assistant.avatarState, mood: assistant.avatarMood)
                }

                HStack(spacing: 6) {
                    Image(systemName: assistant.connectivityMonitor.status.systemImage)
                    Text("\(assistant.networkStatusText) / \(assistant.assistantMode.displayName)")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)

                if assistant.speechInput.isFinalizingSpeakerAnalysis {
                    Text("音声入力を終了し、話者確認を整理しています…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                        .padding(.bottom, 4)
                } else if let speechError = assistant.speechInput.errorMessage {
                    Text(speechError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                        .padding(.bottom, 4)
                } else if assistant.speechInput.isListening {
                    Text("録音中：会話相手の声を端末内で確認しています。周囲の人が録音対象になる場合は、先に説明と同意を得てください。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                        .padding(.bottom, 4)
                } else if !assistant.speechInput.transcript.isEmpty {
                    Text(assistant.speechInput.speakerRecognitionStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                        .padding(.bottom, 4)
                } else if let speakerStatus = assistant.speakerStatusMessage {
                    Text(speakerStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                        .padding(.bottom, 4)
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(assistant.messages) { message in
                            MessageBubble(message: message)
                        }

                        if assistant.isProcessing {
                            HStack {
                                ProgressView()
                                Text("ストラが考え中…")
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal)
                        }
                    }
                    .padding()
                }
                .scrollDismissesKeyboard(.interactively)

                if assistant.canRateLatestResponse {
                    HStack(spacing: 12) {
                        Text("この返答は？")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("役に立った") {
                            assistant.rateLatestResponse(isPositive: true)
                        }
                        .font(.caption)
                        Button("改善が必要") {
                            assistant.rateLatestResponse(isPositive: false)
                        }
                        .font(.caption)
                        if let feedback = assistant.latestResponseFeedback {
                            Text(feedback)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 6)
                }

                Divider()

                HStack(spacing: 8) {
                    Button {
                        assistant.stopCurrentResponse()
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 25))
                    }
                    .accessibilityLabel("応答を停止")

                    Button {
                        assistant.identifyCurrentSpeaker()
                    } label: {
                        Image(systemName: "person.crop.circle.badge.checkmark")
                            .font(.system(size: 25))
                    }
                    .accessibilityLabel("声で会話相手を確認")
                    .disabled(
                        assistant.isProcessing
                        || assistant.speechInput.isListening
                        || assistant.speechInput.isFinalizingSpeakerAnalysis
                        || !assistant.administratorAuthenticator.voiceIdentityManager.canIdentifySpeakers
                    )

                    Button {
                        if assistant.speechInput.isListening {
                            assistant.stopSpeechInput()
                        } else {
                            assistant.startSpeechInput()
                        }
                    } label: {
                        Image(systemName: assistant.speechInput.isListening
                              ? "stop.circle.fill"
                              : "mic.circle.fill")
                            .font(.system(size: 30))
                    }
                    .accessibilityLabel(assistant.speechInput.isListening ? "音声入力を終了" : "音声入力を開始")
                    .disabled(
                        (assistant.isProcessing || assistant.speechInput.isFinalizingSpeakerAnalysis)
                        && !assistant.speechInput.isListening
                    )

                    TextField("ストラに話しかける", text: $assistant.inputText, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                        .focused($isComposerFocused)
                        .submitLabel(.send)
                        .onSubmit {
                            guard !assistant.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                  !assistant.isProcessing,
                                  !assistant.speechInput.isListening,
                                  !assistant.speechInput.isFinalizingSpeakerAnalysis else { return }
                            assistant.send()
                            isComposerFocused = false
                        }

                    Button {
                        assistant.send()
                        isComposerFocused = false
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 30))
                    }
                    .disabled(
                        assistant.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || assistant.isProcessing
                        || assistant.speechInput.isListening
                        || assistant.speechInput.isFinalizingSpeakerAnalysis
                    )
                }
                .padding()

                if !assistant.speechInput.transcript.isEmpty {
                    Text((assistant.speechInput.isListening ? "認識中: " : "音声入力: ") + assistant.speechInput.transcript)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 8)
                }
            }
            .navigationTitle("ストラ")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("キーボードを閉じる") {
                        isComposerFocused = false
                    }
                }

                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        assistant.voiceManager.contextSettings.publicPlaceQuietMode.toggle()
                    } label: {
                        Image(systemName: assistant.voiceManager.contextSettings.publicPlaceQuietMode
                              ? "speaker.slash.fill"
                              : "speaker.wave.2")
                    }
                    .accessibilityLabel(
                        assistant.voiceManager.contextSettings.publicPlaceQuietMode
                            ? "駅・車内向け静音モードを解除"
                            : "駅・車内向け静音モードを有効化"
                    )
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showingLocationSafety = true
                    } label: {
                        Image(systemName: "location.circle")
                    }
                    .accessibilityLabel("現在地・緊急時")

                    Button {
                        showingTranslation = true
                    } label: {
                        Image(systemName: "character.book.closed")
                    }
                    .accessibilityLabel("翻訳")

                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }

                    Button {
                        showingAdmin = true
                    } label: {
                        Image(systemName: assistant.administratorAuthenticator.isAuthenticated
                              ? "person.badge.key.fill"
                              : "person.badge.key")
                    }
                }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            .sheet(isPresented: $showingAdmin) {
                AdministratorView()
            }
            .sheet(isPresented: $showingTranslation) {
                TranslationView()
            }
            .sheet(isPresented: $showingLocationSafety) {
                CurrentLocationSafetyView(
                    voiceManager: assistant.voiceManager,
                    connectivityStatus: assistant.connectivityMonitor.status
                )
            }
            .onChange(of: assistant.pendingConversationTranslation?.id) { _, _ in
                guard let request = assistant.pendingConversationTranslation else { return }

                conversationTranslationConfiguration = TranslationSession.Configuration(
                    source: nil,
                    target: request.targetLanguage.localeLanguage,
                            )
            }
            .translationTask(conversationTranslationConfiguration) { session in
                guard let request = assistant.pendingConversationTranslation else { return }

                do {
                    let response = try await session.translate(request.sourceText)
                    assistant.completeConversationTranslation(response.targetText, requestID: request.id)
                } catch {
                    assistant.failConversationTranslation(error, requestID: request.id)
                }
            }
            .onAppear {
                assistant.setAppIsActive(scenePhase == .active)
                consumeShortcutPromptIfPresent()
            }
            .onDisappear {
                assistant.setAppIsActive(false)
            }
            .onChange(of: scenePhase) { _, newPhase in
                assistant.setAppIsActive(newPhase == .active)
                if newPhase == .active {
                    consumeShortcutPromptIfPresent()
                }
            }
            .task {
                _ = await assistant.speechInput.requestPermissions()
            }
        }
    }

    private func consumeShortcutPromptIfPresent() {
        let key = "stla.pendingShortcutPrompt"
        guard let prompt = UserDefaults.standard.string(forKey: key), !prompt.isEmpty else { return }
        UserDefaults.standard.removeObject(forKey: key)

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            assistant.inputText = prompt
            assistant.send()
        }
    }
}


/// Current location can be shared only after an explicit user action.
/// Coordinate data stays in memory and is not stored as a location history.
private struct CurrentLocationSafetyView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var voiceManager: VoiceManager
    let connectivityStatus: ConnectivityMonitor.Status
    @State private var cameraPosition: MapCameraPosition = .automatic
    @StateObject private var safetyKitStore = OfflineSafetyKitStore()

    private var snapshot: LocationSharePayload? {
        voiceManager.locationSnapshot
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let snapshot {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(
                                snapshot.isFresh() ? "最近取得した現在地" : "最後に取得した位置",
                                systemImage: "location.fill"
                            )
                            .font(.headline)

                            if connectivityStatus != .offline {
                                Map(position: $cameraPosition) {
                                    Marker(
                                        "取得した位置",
                                        coordinate: CLLocationCoordinate2D(
                                            latitude: snapshot.latitude,
                                            longitude: snapshot.longitude
                                        )
                                    )
                                }
                                .frame(height: 210)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .onAppear { updateMap(for: snapshot) }
                                .onChange(of: snapshot) { _, newValue in
                                    updateMap(for: newValue)
                                }
                            } else {
                                Label(
                                    "通信圏外です。地図が読み込めなくても座標は表示できます。",
                                    systemImage: "wifi.slash"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }

                            Text(snapshot.coordinateText)
                                .font(.title3.monospaced())
                                .textSelection(.enabled)

                            Text("位置精度の目安：±\(Int(snapshot.horizontalAccuracyMeters.rounded()))m")
                                .font(.subheadline)

                            Text("取得時刻：\(snapshot.timestamp.formatted(date: .numeric, time: .standard))")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            if snapshot.isFresh() {
                                Label("位置情報は新しい状態です", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .font(.caption)
                            } else {
                                Label("位置情報が古い可能性があります。現在地として共有しないでください。", systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .font(.caption)
                            }

                            HStack(spacing: 18) {
                                ShareLink(item: snapshot.shareText) {
                                    Label("現在地を共有", systemImage: "square.and.arrow.up")
                                }
                                .disabled(!snapshot.isFresh())

                                if let mapURL = snapshot.appleMapsURL {
                                    Link(destination: mapURL) {
                                        Label("地図で開く", systemImage: "map")
                                    }
                                }
                            }
                            .font(.subheadline)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("現在地を取得できていません", systemImage: "location.slash")
                                .font(.headline)
                            Text(voiceManager.locationStatusDescription)
                                .font(.subheadline)
                            Text("位置情報の許可を確認する場合は、iPhoneの「設定」→「プライバシーとセキュリティ」→「位置情報サービス」→「STLA」を開き、「アプリの使用中」を選んでください。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("道に迷った・助けが必要なとき")
                            .font(.headline)
                        Text("まず安全な場所にとどまり、周囲の駅員・店員・近くの大人にも助けを求めてください。位置情報が新しいことを確認してから共有してください。圏外では地図やメッセージが使えない場合があります。")
                            .font(.subheadline)
                        Text("緊急時は日本の警察 110、消防・救急 119 へ連絡してください。通信できない場合は、安全を確保して通信できる場所や周囲の人の助けを探してください。")
                            .font(.subheadline)
                        HStack(spacing: 18) {
                            Link(destination: URL(string: "tel:110")!) {
                                Label("警察 110", systemImage: "phone")
                            }
                            Link(destination: URL(string: "tel:119")!) {
                                Label("消防・救急 119", systemImage: "phone")
                            }
                        }

                        NavigationLink {
                            OfflineSafetyKitView(
                                store: safetyKitStore,
                                voiceManager: voiceManager
                            )
                        } label: {
                            Label("緊急連絡先・オフライン経路メモ", systemImage: "person.crop.circle.badge.plus")
                        }
                    }

                    Text("位置情報はアプリが前面にある間だけ更新します。座標は端末内のメモリで扱い、位置履歴として保存しません。共有ボタンを押すまで、STLAから位置情報を送信することはありません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(voiceManager.locationSamplingDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("現在地・緊急時")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .onAppear {
            voiceManager.setEmergencyLocationMode(true)
        }
        .onDisappear {
            voiceManager.setEmergencyLocationMode(false)
        }
    }

    private func updateMap(for snapshot: LocationSharePayload) {
        let center = CLLocationCoordinate2D(
            latitude: snapshot.latitude,
            longitude: snapshot.longitude
        )
        cameraPosition = .region(
            MKCoordinateRegion(
                center: center,
                span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
            )
        )
    }
}

private struct MessageBubble: View {
    let message: AssistantMessage

    private var isUserMessage: Bool {
        if case .user = message.role { return true }
        return false
    }

    private var bubbleColor: Color {
        switch message.role {
        case .user:
            return Color.accentColor.opacity(0.16)
        case .assistant:
            return Color(.secondarySystemBackground)
        case .system:
            return Color.orange.opacity(0.12)
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if isUserMessage {
                Spacer(minLength: 44)
            }

            VStack(alignment: .leading, spacing: 4) {
                if case .system = message.role {
                    Label("STLA", systemImage: "info.circle")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text(message.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(bubbleColor, in: RoundedRectangle(cornerRadius: 16))
            .frame(maxWidth: 320, alignment: isUserMessage ? .trailing : .leading)

            if !isUserMessage {
                Spacer(minLength: 44)
            }
        }
        .padding(.horizontal, 8)
    }
}

private struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var assistant: AssistantViewModel
    @State private var confirmsMemoryDeletion = false
    @State private var confirmsLearningDeletion = false
    @State private var learningRuleDraft = ""
    @State private var learningRuleKind: AdaptiveLearningStore.RuleKind = .preference
    @State private var learningStatusMessage: String?
    @State private var personalityDraftTraits = PersonalityProfileStore.Traits.baseline
    @State private var personalityProposalReason = ""
    @State private var personalityStatusMessage: String?
    @State private var confirmsPersonalityReset = false

    private static func timeToday(minutes: Int) -> Date {
        Calendar.current.date(
            bySettingHour: minutes / 60,
            minute: minutes % 60,
            second: 0,
            of: .now
        ) ?? .now
    }

    private static func minutesSinceMidnight(_ date: Date) -> Int {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("相棒モード") {
                    Toggle(
                        "実行結果を逐一表示",
                        isOn: $assistant.companionPreferences.showRoutineActionResults
                    )

                    Text("オフにすると、STLAは通常の内部処理や成功した操作結果を会話へ逐一表示せず、自然な相棒として応答します。失敗や権限不足など、対応が必要な情報は表示します。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Toggle("フレネミー調の軽いツッコミ", isOn: $assistant.companionPreferences.freenemyModeEnabled)
                    Text("軽い皮肉や会話の流れに合ったツッコミを使います。深刻な相談では冗談を止め、人格・容姿・身体・属性を攻撃する表現は使いません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("2Dアバター") {
                    Toggle("2Dアバターを表示", isOn: $assistant.companionPreferences.avatarEnabled)
                    Text("オフにすると、メイン画面の2Dキャラクターだけを非表示にします。音声・会話・その他の機能はそのまま使えます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("自発的な会話") {
                    Toggle(
                        "ストラから話しかける",
                        isOn: Binding(
                            get: { assistant.companionPreferences.proactiveConversationEnabled },
                            set: { enabled in
                                assistant.companionPreferences.proactiveConversationEnabled = enabled
                                assistant.setAppIsActive(scenePhase == .active)
                            }
                        )
                    )
                    Picker("話しかける間隔", selection: $assistant.companionPreferences.proactiveIntervalMinutes) {
                        Text("15分").tag(15)
                        Text("30分").tag(30)
                        Text("45分").tag(45)
                        Text("1時間").tag(60)
                        Text("1時間30分").tag(90)
                        Text("2時間").tag(120)
                    }
                    .disabled(!assistant.companionPreferences.proactiveConversationEnabled)
                    Text("アプリを開いている間に、会話のきっかけや雑学などを自発的に提案します。初期設定は30分間隔です。平日の授業時間中は自発的な声かけ自体を停止します。移動中や手動静音中は音声を出さず、iOSがアプリを停止している間は動作しません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Toggle("毎日19:00に静かな振り返り通知", isOn: $assistant.companionPreferences.eveningReminderEnabled)
                    Text(assistant.companionPreferences.notificationStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("日々の楽しみ") {
                    Toggle("今日の振り返り機能", isOn: $assistant.companionPreferences.dailyRecapEnabled)
                    Text("「今日のまとめ」と話しかけると、管理者認証中の中期記憶と取得済みの公開トレンドを使って振り返ります。記録にない予定や出来事は作りません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("ミニゲーム: しりとり、クイズ、なぞなぞ、安全な推理ゲームに対応。例：「しりとりしよう」「クイズ開始」。終了するときは「ゲーム終了」と話しかけてください。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("「暇」「雑学」「ストラの興味」などで、雑学や話題の提案も頼めます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("人格・自己改善") {
                    if assistant.administratorAuthenticator.isAuthenticated {
                        Text("ストラの名前・一人称・誠実さ・安全・認証・プライバシーの原則は固定されています。ここでは会話表現だけを調整できます。変更は提案として保存され、管理者が承認するまで反映されません。")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        LabeledContent(
                            "承認済みの人格調整",
                            value: "\(assistant.personalityProfileStore.approvedAdjustmentCount)回"
                        )
                        LabeledContent(
                            "却下された人格調整",
                            value: "\(assistant.personalityProfileStore.rejectedAdjustmentCount)回"
                        )

                        if let proposal = assistant.personalityProfileStore.pendingProposal {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("承認待ちの変更案")
                                    .font(.headline)
                                Text(proposal.reason)
                                    .font(.subheadline)
                                Text("ユーモア: \(Int((proposal.proposedTraits.humor * 100).rounded()))% / 説明量: \(Int((proposal.proposedTraits.detailLevel * 100).rounded()))%")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text("現在の人格はまだ変更されていません。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                HStack {
                                    Button("この変更案を承認") {
                                        let succeeded = assistant.personalityProfileStore.approveProposal(
                                            id: proposal.id,
                                            isAdministratorAuthenticated: assistant.administratorAuthenticator.isAuthenticated
                                        )
                                        if succeeded {
                                            personalityDraftTraits = assistant.personalityProfileStore.traits
                                            personalityProposalReason = ""
                                            personalityStatusMessage = "人格の調整を承認し、端末内に保存しました。"
                                        } else {
                                            personalityStatusMessage = "人格の変更を保存できませんでした。"
                                        }
                                    }
                                    .buttonStyle(.borderedProminent)

                                    Button("却下", role: .destructive) {
                                        let succeeded = assistant.personalityProfileStore.rejectProposal(
                                            id: proposal.id,
                                            isAdministratorAuthenticated: assistant.administratorAuthenticator.isAuthenticated
                                        )
                                        personalityStatusMessage = succeeded
                                            ? "変更案を却下しました。現在の人格は維持されます。"
                                            : "変更案を却下できませんでした。"
                                        personalityDraftTraits = assistant.personalityProfileStore.traits
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        } else {
                            Text("表現の調整案")
                                .font(.headline)
                            Group {
                                Text("親しみやすさ: \(Int((personalityDraftTraits.warmth * 100).rounded()))%")
                                Slider(value: $personalityDraftTraits.warmth, in: 0...1, step: 0.05)

                                Text("ユーモア: \(Int((personalityDraftTraits.humor * 100).rounded()))%")
                                Slider(value: $personalityDraftTraits.humor, in: 0...1, step: 0.05)

                                Text("丁寧さ: \(Int((personalityDraftTraits.formality * 100).rounded()))%")
                                Slider(value: $personalityDraftTraits.formality, in: 0...1, step: 0.05)

                                Text("好奇心: \(Int((personalityDraftTraits.curiosity * 100).rounded()))%")
                                Slider(value: $personalityDraftTraits.curiosity, in: 0...1, step: 0.05)

                                Text("自発性: \(Int((personalityDraftTraits.initiative * 100).rounded()))%")
                                Slider(value: $personalityDraftTraits.initiative, in: 0...1, step: 0.05)

                                Text("説明量: \(Int((personalityDraftTraits.detailLevel * 100).rounded()))%")
                                Slider(value: $personalityDraftTraits.detailLevel, in: 0...1, step: 0.05)
                            }
                            .font(.subheadline)

                            TextField("変更理由（例：説明を詳しくする）", text: $personalityProposalReason, axis: .vertical)
                                .lineLimit(2...3)

                            Button("人格の変更案を作成") {
                                let proposalID = assistant.personalityProfileStore.proposeAdjustment(
                                    reason: personalityProposalReason,
                                    proposedTraits: personalityDraftTraits,
                                    isAdministratorAuthenticated: assistant.administratorAuthenticator.isAuthenticated
                                )
                                personalityStatusMessage = proposalID == nil
                                    ? "変更案を作成できませんでした。理由・認証状態・保存領域を確認してください。"
                                    : "変更案を保存しました。承認するまでは現在の人格は変わりません。"
                            }
                            .disabled(
                                personalityProposalReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || personalityDraftTraits.clamped() == assistant.personalityProfileStore.traits
                            )
                        }

                        Button("人格を初期設定に戻す", role: .destructive) {
                            confirmsPersonalityReset = true
                        }
                        .disabled(
                            assistant.personalityProfileStore.traits == PersonalityProfileStore.Traits.baseline
                            && assistant.personalityProfileStore.pendingProposal == nil
                        )

                        if let persistenceError = assistant.personalityProfileStore.persistenceErrorMessage {
                            Label(persistenceError, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    } else {
                        Text("管理者認証後に、ストラの会話表現の調整と変更案の承認を行えます。名前・基本人格・安全原則は常に固定されています。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let personalityStatusMessage {
                        Text(personalityStatusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("自己学習・深層学習") {
                    if assistant.administratorAuthenticator.isAuthenticated {
                        Toggle(
                            "自己学習を有効化",
                            isOn: $assistant.companionPreferences.selfLearningEnabled
                        )
                        Text("管理者が明示的に教えた学習メモと、回答への評価傾向を端末内に保存し、次回以降の管理者向け回答へ反映します。会話全文・音声・検索履歴を学習データとして保存しません。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("個人化された学習メモ・評価データは管理者認証中のみ表示・変更できます。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Toggle(
                        "端末内の深層学習モデルを使用",
                        isOn: Binding(
                            get: { assistant.companionPreferences.onDeviceDeepLearningEnabled },
                            set: { assistant.setOnDeviceDeepLearningEnabled($0) }
                        )
                    )
                    Text(assistant.deepLearningStatusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("生成AI本体は学習済みモデルを端末内で推論に使用します。さらに、回答評価を使って小型ニューラルネットワークを端末内で更新し、回答の長さや構成の好みを学習します。生成AI本体の重みは会話から直接変更しません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if assistant.administratorAuthenticator.isAuthenticated {
                        Picker("学習メモの種類", selection: $learningRuleKind) {
                            ForEach(AdaptiveLearningStore.RuleKind.allCases) { kind in
                                Text(kind.displayName).tag(kind)
                            }
                        }
                        TextField("ストラに学習させる内容", text: $learningRuleDraft, axis: .vertical)
                            .lineLimit(2...4)
                        Text("会話から登録する場合は「学習して：回答は最初に要点を示す」のように入力できます。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("学習メモを登録") {
                            let succeeded = assistant.teachAdaptiveLearningRule(
                                learningRuleDraft,
                                kind: learningRuleKind
                            )
                            if succeeded {
                                learningRuleDraft = ""
                                learningStatusMessage = "学習メモを端末内に保存しました。"
                            } else if !assistant.companionPreferences.selfLearningEnabled {
                                learningStatusMessage = "自己学習を有効にしてください。"
                            } else {
                                learningStatusMessage = "保存できませんでした。内容・秘密情報・保存上限・保存領域を確認してください。"
                            }
                        }
                        .disabled(
                            !assistant.companionPreferences.selfLearningEnabled
                            || learningRuleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )

                        if let learningStatusMessage {
                            Text(learningStatusMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let learningError = assistant.adaptiveLearningStore.persistenceErrorMessage {
                            Label(learningError, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        LabeledContent("登録した学習メモ", value: "\(assistant.adaptiveLearningStore.rules.count) / 60")
                        LabeledContent("役に立った評価", value: "\(assistant.adaptiveLearningStore.helpfulFeedbackCount)件")
                        LabeledContent("改善が必要な評価", value: "\(assistant.adaptiveLearningStore.unhelpfulFeedbackCount)件")
                        LabeledContent("ニューラル学習サンプル", value: "\(assistant.adaptiveLearningStore.networkTrainingSampleCount)件")
                        LabeledContent("保留検証データ", value: "\(assistant.adaptiveLearningStore.validationSampleCount)件")
                        LabeledContent("性能悪化時の復元", value: "\(assistant.adaptiveLearningStore.rollbackCount)回")
                        Text(assistant.adaptiveLearningStore.selfEvaluationSummary())
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        ForEach(assistant.adaptiveLearningStore.rules) { rule in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(rule.kind.displayName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("削除", role: .destructive) {
                                        assistant.removeAdaptiveLearningRule(id: rule.id)
                                    }
                                    .font(.caption)
                                }
                                Text(rule.text)
                                    .font(.subheadline)
                            }
                        }

                        Button("自己学習データをすべて削除", role: .destructive) {
                            confirmsLearningDeletion = true
                        }
                    }
                }

                Section("自己開発") {
                    if assistant.administratorAuthenticator.isAuthenticated {
                        Text("ストラ自身が改善点を考え、実装方針・Swiftコード・テスト案を作成します。生成コードは端末内に提案として保存し、実行・アプリへの自動適用はしません。管理者が内容を確認し、採用候補として承認した後も、実装・コードレビュー・テスト・ビルドは別途必要です。")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Button {
                            assistant.requestSelfDevelopmentProposal()
                        } label: {
                            Label(
                                assistant.isGeneratingSelfDevelopmentProposal
                                    ? "機能改善案を検討中…"
                                    : "ストラに自己開発を依頼",
                                systemImage: "hammer.circle"
                            )
                        }
                        .disabled(
                            assistant.isGeneratingSelfDevelopmentProposal
                            || assistant.isProcessing
                            || !assistant.companionPreferences.selfLearningEnabled
                        )

                        LabeledContent(
                            "確認待ち",
                            value: "\(assistant.selfDevelopmentStore.pendingCount)件"
                        )
                        LabeledContent(
                            "採用候補として承認済み",
                            value: "\(assistant.selfDevelopmentStore.approvedCount)件"
                        )

                        ForEach(assistant.selfDevelopmentStore.proposals.prefix(8)) { proposal in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(proposal.draft.title)
                                        .font(.headline)
                                    Spacer()
                                    Text(proposal.status.displayName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Text("解決する問題: \(proposal.draft.problem)")
                                    .font(.subheadline)
                                Text("期待する効果: \(proposal.draft.benefit)")
                                    .font(.subheadline)
                                Text("実装方針: \(proposal.draft.implementationPlan)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                DisclosureGroup("生成されたSwiftコードとテスト案") {
                                    Text(proposal.draft.swiftCode)
                                        .font(.system(.caption, design: .monospaced))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text("テスト案: \(proposal.draft.testPlan)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                if proposal.status == .awaitingReview {
                                    HStack {
                                        Button("採用候補として承認") {
                                            _ = assistant.approveSelfDevelopmentProposal(id: proposal.id)
                                        }
                                        .buttonStyle(.borderedProminent)

                                        Button("却下", role: .destructive) {
                                            _ = assistant.rejectSelfDevelopmentProposal(id: proposal.id)
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                }

                                Button("この提案を削除", role: .destructive) {
                                    _ = assistant.selfDevelopmentStore.remove(
                                        id: proposal.id,
                                        isAdministratorAuthenticated: assistant.administratorAuthenticator.isAuthenticated
                                    )
                                }
                                .font(.caption)
                            }
                            .padding(.vertical, 4)
                        }

                        if let status = assistant.selfDevelopmentStatusMessage {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let error = assistant.selfDevelopmentStore.persistenceErrorMessage {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        Divider()

                        Text("自作スキルは、既存の回答モード・出力形式・口調を組み合わせた限定機能です。承認後は「スキル実行: 呼び出し名\n依頼内容」で使えます。生成コードを実行したり、端末の権限や安全設定を変更したりはしません。")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Button {
                            assistant.requestSelfDevelopedSkill()
                        } label: {
                            Label(
                                assistant.isGeneratingSelfDevelopedSkill
                                    ? "自作スキルを設計中…"
                                    : "新しい自作スキルを考案",
                                systemImage: "sparkles.rectangle.stack"
                            )
                        }
                        .disabled(
                            assistant.isGeneratingSelfDevelopedSkill
                            || assistant.isProcessing
                            || !assistant.companionPreferences.selfLearningEnabled
                        )

                        LabeledContent(
                            "承認待ちスキル",
                            value: "\(assistant.selfDevelopedSkillStore.pendingCount)件"
                        )
                        LabeledContent(
                            "有効なスキル",
                            value: "\(assistant.selfDevelopedSkillStore.activeCount)件"
                        )

                        ForEach(assistant.selfDevelopedSkillStore.proposals.prefix(8)) { skill in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(skill.draft.title)
                                        .font(.headline)
                                    Spacer()
                                    Text(skill.status.displayName)
                                        .font(.caption)
                                        .foregroundStyle(skill.status == .active ? .green : .secondary)
                                }

                                Text("呼び出し名: \(skill.draft.command)")
                                    .font(.subheadline)
                                Text("目的: \(skill.draft.purpose)")
                                    .font(.caption)
                                Text("動作: \(skill.draft.responseMode.displayName)・\(skill.draft.outputFormat.displayName)・\(skill.draft.tone.displayName)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                if skill.status == .active {
                                    Text("使用例: スキル実行: \(skill.draft.command)\n依頼内容")
                                        .font(.system(.caption, design: .monospaced))
                                        .textSelection(.enabled)
                                } else if skill.status == .awaitingReview {
                                    HStack {
                                        Button("承認して有効化") {
                                            _ = assistant.approveSelfDevelopedSkill(id: skill.id)
                                        }
                                        .buttonStyle(.borderedProminent)

                                        Button("却下", role: .destructive) {
                                            _ = assistant.rejectSelfDevelopedSkill(id: skill.id)
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                }

                                Button("このスキルを削除", role: .destructive) {
                                    _ = assistant.selfDevelopedSkillStore.remove(
                                        id: skill.id,
                                        isAdministratorAuthenticated: assistant.administratorAuthenticator.isAuthenticated
                                    )
                                }
                                .font(.caption)
                            }
                            .padding(.vertical, 4)
                        }

                        if let status = assistant.selfDevelopedSkillStatusMessage {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let error = assistant.selfDevelopedSkillStore.persistenceErrorMessage {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    } else {
                        Text("自己開発案の作成・閲覧・承認には管理者認証が必要です。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("言語") {
                    Label("標準言語", systemImage: "globe")
                    Text("日本語")
                        .foregroundStyle(.secondary)

                    Text("翻訳機能では、翻訳先の標準言語として日本語を使用します。翻訳画面から英語、中国語、韓国語などの言語へ変更できます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("音声") {
                    Toggle(
                        "音声出力",
                        isOn: Binding(
                            get: { assistant.voiceManager.isVoiceEnabled },
                            set: { assistant.voiceManager.setVoiceEnabled($0) }
                        )
                    )

                    Picker(
                        "声",
                        selection: Binding(
                            get: { assistant.voiceManager.selectedGender },
                            set: { assistant.voiceManager.setGender($0) }
                        )
                    ) {
                        ForEach(VoiceGender.allCases) { gender in
                            Text(gender.displayName).tag(gender)
                        }
                    }
                }

                Section("話しかけるタイミング") {
                    Toggle(
                        "位置・移動状況に合わせて音声を調整",
                        isOn: Binding(
                            get: { assistant.voiceManager.contextSettings.locationAwarenessEnabled },
                            set: { assistant.voiceManager.setLocationAwarenessEnabled($0) }
                        )
                    )

                    Text(assistant.voiceManager.speechEnvironmentDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Toggle(
                        "駅・車内・人の多い場所では音声を控える（手動）",
                        isOn: $assistant.voiceManager.contextSettings.publicPlaceQuietMode
                    )

                    Toggle(
                        "平日の授業時間は音声を停止",
                        isOn: $assistant.voiceManager.contextSettings.schoolQuietHoursEnabled
                    )

                    DatePicker(
                        "授業開始",
                        selection: Binding(
                            get: { Self.timeToday(minutes: assistant.voiceManager.contextSettings.schoolQuietStartMinutes) },
                            set: { assistant.voiceManager.contextSettings.schoolQuietStartMinutes = Self.minutesSinceMidnight($0) }
                        ),
                        displayedComponents: .hourAndMinute
                    )

                    DatePicker(
                        "授業終了",
                        selection: Binding(
                            get: { Self.timeToday(minutes: assistant.voiceManager.contextSettings.schoolQuietEndMinutes) },
                            set: { assistant.voiceManager.contextSettings.schoolQuietEndMinutes = Self.minutesSinceMidnight($0) }
                        ),
                        displayedComponents: .hourAndMinute
                    )

                    Text("位置情報はアプリが前面で開いている間だけ更新し、バックグラウンドでは停止します。座標は端末内で音声調整と現在地表示に使い、履歴やクラウドには保存しません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("移動速度が一定以上なら音声を自動で控えます。通信圏外で高速移動している間は、自発的な話しかけも控えます。駅ホームや線路の近さ自体はGPSだけでは正確に判定できないため、停車中や駅周辺では画面左上の静音ボタンを使ってください。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("接続") {
                    Label(
                        assistant.networkStatusText,
                        systemImage: assistant.connectivityMonitor.status.systemImage
                    )
                    Text("基本会話はローカル優先で動作します。オンライン機能は接続時だけ利用する設計です。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("オンライン検索を使うと、入力した検索語が検索提供元へ送信されます。検索要求に管理者の長期・中期記憶や会話履歴を添付しない設計です。個人情報や秘密を含む文章は検索語にしないでください。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("記憶") {
                    Text("保存された長期記憶: \(assistant.memoryStore.memories.count)件")
                    Text("中期記憶: \(assistant.memoryStore.mediumTermMemories.count)件")
                    Text("管理者認証中のみ、長期・中期記憶を会話コンテキストへ提供します。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("記憶ファイルはiOSのファイル保護を有効にして保存します。端末がロックされている間は、他のアプリから読み出せないよう保護されます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let storageError = assistant.memoryStore.persistenceErrorMessage {
                        Label(storageError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Button("長期記憶をすべて削除", role: .destructive) {
                        assistant.memoryStore.clear()
                    }

                    Button("中期記憶をすべて削除", role: .destructive) {
                        assistant.memoryStore.clearMediumTerm()
                    }
                    Button("長期・中期記憶をすべて削除", role: .destructive) {
                        confirmsMemoryDeletion = true
                    }
                }

                Section("開発者モード") {
                    Toggle("診断情報を表示", isOn: $assistant.companionPreferences.developerModeEnabled)
                    if assistant.companionPreferences.developerModeEnabled {
                        LabeledContent("応答回数", value: "\(assistant.companionPreferences.assistantResponseCount)回")
                        LabeledContent("直近の応答時間", value: "\(assistant.companionPreferences.lastResponseDurationMilliseconds) ms")
                        LabeledContent("最終応答", value: assistant.companionPreferences.lastResponseAt?.formatted(date: .abbreviated, time: .shortened) ?? "記録なし")
                        LabeledContent("良い評価", value: "\(assistant.companionPreferences.positiveFeedbackCount)件")
                        LabeledContent("改善評価", value: "\(assistant.companionPreferences.negativeFeedbackCount)件")
                        LabeledContent("ネットワーク", value: assistant.networkStatusText)
                        LabeledContent("音声環境", value: assistant.voiceManager.speechEnvironmentDescription)
                        LabeledContent("公開トレンド更新", value: SocialFeedMonitor.shared.lastUpdatedAt?.formatted(date: .abbreviated, time: .shortened) ?? "未取得")
                        Text("会話本文・音声・位置履歴は診断ログに保存しません。表示するのは件数・処理時間・状態などの概要だけです。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("診断カウンターをリセット", role: .destructive) {
                            assistant.companionPreferences.resetDiagnostics()
                        }
                    }
                }
            }
            .onAppear {
                personalityDraftTraits = assistant.personalityProfileStore.pendingProposal?.proposedTraits
                    ?? assistant.personalityProfileStore.traits
                if assistant.voiceManager.contextSettings.locationAwarenessEnabled {
                    assistant.voiceManager.requestLocationPermissionIfNeeded()
                }
            }
            .navigationTitle("設定")
            .confirmationDialog(
                "自己学習データを削除しますか？",
                isPresented: $confirmsLearningDeletion,
                titleVisibility: .visible
            ) {
                Button("自己学習データを削除", role: .destructive) {
                    assistant.clearAdaptiveLearningData()
                    learningStatusMessage = "自己学習メモと評価傾向を削除しました。"
                }
                Button("キャンセル", role: .cancel) { }
            } message: {
                Text("登録済み学習メモと評価傾向を削除します。長期・中期記憶は削除されません。")
            }
            .confirmationDialog(
                "ストラの人格設定を初期状態に戻しますか？",
                isPresented: $confirmsPersonalityReset,
                titleVisibility: .visible
            ) {
                Button("初期設定に戻す", role: .destructive) {
                    let succeeded = assistant.personalityProfileStore.restoreDefaults(
                        isAdministratorAuthenticated: assistant.administratorAuthenticator.isAuthenticated
                    )
                    if succeeded {
                        personalityDraftTraits = assistant.personalityProfileStore.traits
                        personalityProposalReason = ""
                        personalityStatusMessage = "人格を初期設定に戻しました。"
                    } else {
                        personalityStatusMessage = "人格を初期設定に戻せませんでした。"
                    }
                }
                Button("キャンセル", role: .cancel) { }
            } message: {
                Text("承認済みの会話表現を初期状態へ戻し、保留中の変更案を破棄します。名前・安全原則などの固定ルールは変わりません。")
            }
            .alert("すべての記憶を削除しますか？", isPresented: $confirmsMemoryDeletion) {
                Button("削除", role: .destructive) {
                    assistant.memoryStore.clearAll()
                }
                Button("キャンセル", role: .cancel) { }
            } message: {
                Text("保存されている長期記憶と中期記憶を削除します。削除後は元に戻せません。")
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完了") {
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct AdministratorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var assistant: AssistantViewModel
    @State private var authenticating = false
    @State private var knownPersonName = ""
    @State private var knownPersonRelationship: KnownPersonRelationship = .friend
    @State private var knownPersonConsentConfirmed = false
    @State private var registeringKnownPerson = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if assistant.companionPreferences.avatarEnabled {
                    VoiceAuthenticationAvatarView(
                        isActive: authenticating,
                        isAuthenticated: assistant.administratorAuthenticator.isAuthenticated
                    )
                }

                Text(assistant.administratorAuthenticator.isAuthenticated
                     ? "管理者として認証済み"
                     : "iPhoneの本人確認と声の照合を行います")
                    .font(.headline)

                Text("管理者認証では、まずiPhone本体のFace ID/Touch IDまたはパスコードで本人確認し、その後に登録した声の特徴を端末内で照合します。声の一致だけでは管理者権限を付与しません。友人・家族の声を登録する場合は本人の明示的な同意が必要です。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Text("声の照合は録音音声や似た声を完全に見分けられる保証はありません。重要な情報を守るため、iPhone本体の画面ロックも有効にしてください。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                if !assistant.administratorAuthenticator.isAuthenticated {
                    if !assistant.administratorAuthenticator.voiceIdentityManager.isEnrolled {
                        VStack(spacing: 10) {
                            if assistant.administratorAuthenticator.voiceIdentityManager.isEnrolling {
                                let step = assistant.administratorAuthenticator.voiceIdentityManager.enrollmentStep
                                let prompts = assistant.administratorAuthenticator.voiceIdentityManager.enrollmentPrompts
                                if let prompt = prompts.first(where: { $0.id == step }) {
                                    Text("登録 \(step) / \(prompts.count)")
                                        .font(.subheadline.bold())
                                    Text("次の言葉を自然に話してください")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text("「\(prompt.text)」")
                                        .font(.headline)
                                        .multilineTextAlignment(.center)
                                }
                                ProgressView(
                                    value: Double(step),
                                    total: Double(max(assistant.administratorAuthenticator.voiceIdentityManager.enrollmentPrompts.count, 1))
                                )
                                .padding(.horizontal)
                            }

                            Button(authenticating ? "本人確認・声を登録中…" : "本人確認して管理者の声を登録") {
                                authenticating = true
                                Task {
                                    _ = await assistant.administratorAuthenticator.enrollAdministratorVoice()
                                    authenticating = false
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(authenticating)
                        }
                    } else {
                        Button(authenticating ? "本人確認中…" : "端末と声で管理者確認") {
                            authenticating = true
                            Task {
                                _ = await assistant.administratorAuthenticator.authenticateByVoice()
                                authenticating = false
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(authenticating)
                    }
                } else {
                    Text("利用中は時間経過で自動失効しませんが、アプリをバックグラウンドへ移すと自動ロックします。再開時はiPhone本体の本人確認と声の照合が必要です。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button("登録した声の特徴をすべて削除", role: .destructive) {
                        assistant.administratorAuthenticator.removeVoiceEnrollment()
                    }

                    Button("ロック") {
                        assistant.administratorAuthenticator.lock()
                    }
                    .buttonStyle(.bordered)

                    Button("管理者操作テスト") {
                        Task {
                            await assistant.execute(ProtectedExampleAction())
                        }
                    }
                    .buttonStyle(.borderedProminent)

                    GroupBox("友人・家族の声登録") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("登録する本人に、声の特徴をこのiPhone内に保存して会話相手の確認に使うことを説明し、本人の明示的な同意を得てください。本人がその場にいる状態で登録します。")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            TextField("呼び名（40文字以内）", text: $knownPersonName)
                                .textFieldStyle(.roundedBorder)

                            Picker("関係", selection: $knownPersonRelationship) {
                                ForEach(KnownPersonRelationship.allCases) { relationship in
                                    Text(relationship.displayName).tag(relationship)
                                }
                            }

                            Toggle(
                                "本人から声の登録・照合への同意を得ています",
                                isOn: $knownPersonConsentConfirmed
                            )

                            if assistant.administratorAuthenticator.voiceIdentityManager.isEnrolling {
                                let manager = assistant.administratorAuthenticator.voiceIdentityManager
                                if let prompt = manager.knownPersonEnrollmentPrompts.first(where: { $0.id == manager.enrollmentStep }) {
                                    Text("登録 \(manager.enrollmentStep) / \(manager.knownPersonEnrollmentPrompts.count)")
                                        .font(.caption.bold())
                                    Text("本人が次の言葉を話してください：\(prompt.text)")
                                        .font(.caption)
                                }
                                ProgressView(
                                    value: Double(assistant.administratorAuthenticator.voiceIdentityManager.enrollmentStep),
                                    total: Double(max(assistant.administratorAuthenticator.voiceIdentityManager.knownPersonEnrollmentPrompts.count, 1))
                                )
                            }

                            Button(registeringKnownPerson ? "声を登録中…" : "同意を確認して声を登録") {
                                registeringKnownPerson = true
                                Task {
                                    let succeeded = await assistant.administratorAuthenticator.enrollKnownPersonVoice(
                                        name: knownPersonName,
                                        relationship: knownPersonRelationship,
                                        consentConfirmed: knownPersonConsentConfirmed
                                    )
                                    registeringKnownPerson = false
                                    if succeeded {
                                        knownPersonName = ""
                                        knownPersonConsentConfirmed = false
                                    }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(
                                registeringKnownPerson
                                || knownPersonName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || !knownPersonConsentConfirmed
                            )

                            Text("声の生データは保存せず、短い録音から特徴量を作成します。特徴量はパスコード設定済みのこのiPhoneに限定してKeychainへ保存します。登録は最大20人です。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)

                            if !assistant.administratorAuthenticator.voiceIdentityManager.knownPeople.isEmpty {
                                Divider()
                                Text("登録済み")
                                    .font(.subheadline.bold())
                                ForEach(assistant.administratorAuthenticator.voiceIdentityManager.knownPeople) { person in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(person.displayName)
                                            Text(person.relationship.displayName)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Button("削除", role: .destructive) {
                                            assistant.administratorAuthenticator.removeKnownPersonVoice(id: person.id)
                                        }
                                        .font(.caption)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                if let errorMessage = assistant.administratorAuthenticator.errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                Spacer()
            }
            .padding()
            .navigationTitle("管理者")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完了") {
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct VoiceAuthenticationAvatarView: View {
    let isActive: Bool
    let isAuthenticated: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(.thinMaterial)
                .frame(width: 150, height: 150)

            VStack(spacing: 8) {
                // Closed eyes: the avatar behaves modestly while offering its hand.
                HStack(spacing: 22) {
                    Capsule()
                        .frame(width: 18, height: 3)
                    Capsule()
                        .frame(width: 18, height: 3)
                }

                Image(systemName: isAuthenticated
                      ? "checkmark.circle.fill"
                      : "hand.raised.fill")
                    .font(.system(size: 48))
                    .symbolEffect(.pulse, isActive: isActive)

                Text(isAuthenticated ? "確認しました" : "声をお聞かせください")
                    .font(.caption)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            isAuthenticated
                ? "目を閉じたSTLAアバター。管理者を確認しました。"
                : "目を閉じて手を差し出しているSTLAアバター。声で管理者確認を行います。"
        )
    }
}

