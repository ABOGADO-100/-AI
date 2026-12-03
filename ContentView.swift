import SwiftUI
import Translation

struct ContentView: View {
    @EnvironmentObject private var assistant: AssistantViewModel
    @State private var showingSettings = false
    @State private var showingAdmin = false
    @State private var showingTranslation = false
    @State private var conversationTranslationConfiguration = TranslationSession.Configuration(
        source: nil,
        target: Locale.Language(identifier: "ja"),
        preferredStrategy: .highFidelity
    )

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                AnimatedAvatarCharacterView(state: assistant.avatarState)

                HStack(spacing: 6) {
                    Image(systemName: assistant.connectivityMonitor.status.systemImage)
                    Text("\(assistant.networkStatusText) / \(assistant.assistantMode.displayName)")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)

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

                Divider()

                HStack(spacing: 8) {
                    Button {
                        if assistant.speechInput.isListening {
                            assistant.useSpeechTranscript()
                        } else {
                            assistant.startSpeechInput()
                        }
                    } label: {
                        Image(systemName: assistant.speechInput.isListening
                              ? "stop.circle.fill"
                              : "mic.circle.fill")
                            .font(.system(size: 30))
                    }

                    TextField("ストラに話しかける", text: $assistant.inputText, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)

                    Button {
                        assistant.send()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 30))
                    }
                    .disabled(
                        assistant.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || assistant.isProcessing
                    )
                }
                .padding()

                if !assistant.speechInput.transcript.isEmpty {
                    Text("認識中: " + assistant.speechInput.transcript)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 8)
                }
            }
            .navigationTitle("ストラ")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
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
            .onChange(of: assistant.pendingConversationTranslation?.id) { _, _ in
                guard let request = assistant.pendingConversationTranslation else { return }

                conversationTranslationConfiguration = TranslationSession.Configuration(
                    source: nil,
                    target: request.targetLanguage.localeLanguage,
                    preferredStrategy: .highFidelity
                )
            }
            .translationTask(conversationTranslationConfiguration) { session in
                guard let request = assistant.pendingConversationTranslation else { return }

                do {
                    let response = try await session.translate(request.sourceText)
                    assistant.completeConversationTranslation(response.targetText)
                } catch {
                    assistant.failConversationTranslation(error)
                }
            }
            .task {
                _ = await assistant.speechInput.requestPermissions()
            }
        }
    }
}

private struct SettingsView: View {
    @Environment(.dismiss) private var dismiss
    @EnvironmentObject private var assistant: AssistantViewModel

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
                        "公共の場所では音声を控える（手動）",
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

                    Text("初期設定は平日8:30〜16:00です。授業時間に合わせて変更できます。位置情報は端末内で移動速度の判定に使い、移動履歴は保存しません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("公共施設・駅・車内にいることを位置情報だけで確実に判定することはできません。必要に応じて手動静音を有効にしてください。")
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
                }

                Section("記憶") {
                    Text("保存された長期記憶: \(assistant.memoryStore.memories.count)件")
                    Text("中期記憶: \(assistant.memoryStore.mediumTermMemories.count)件")
                    Text("管理者認証中のみ、長期・中期記憶を会話コンテキストへ提供します。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("長期記憶をすべて削除", role: .destructive) {
                        assistant.memoryStore.clear()
                    }
                }
            }
            .onAppear {
                if assistant.voiceManager.contextSettings.locationAwarenessEnabled {
                    assistant.voiceManager.requestLocationPermissionIfNeeded()
                }
            }
            .navigationTitle("設定")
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

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                VoiceAuthenticationAvatarView(
                    isActive: authenticating,
                    isAuthenticated: assistant.administratorAuthenticator.isAuthenticated
                )

                Text(assistant.administratorAuthenticator.isAuthenticated
                     ? "管理者として認証済み"
                     : "声で管理者確認を行います")
                    .font(.headline)

                Text("顔認証は使用しません。管理者の声の特徴・話し方・抑揚を使ってローカルで確認します。")
                    .font(.caption)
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

                            Button(authenticating ? "声を登録中…" : "管理者の声を登録") {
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
                        Button(authenticating ? "声を確認中…" : "声で管理者確認") {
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
                    Text("管理者セッションは時間経過では失効しません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button("登録した声を削除", role: .destructive) {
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

