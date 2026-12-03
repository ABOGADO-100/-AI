import SwiftUI
import Translation

struct ContentView: View {
    @EnvironmentObject private var assistant: AssistantViewModel
    @State private var showingSettings = false
    @State private var showingAdmin = false
    @State private var showingTranslation = false
    @Environment(\.scenePhase) private var scenePhase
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
                                Text("STLAが考え中…")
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

                    TextField("STLAに話しかける", text: $assistant.inputText, axis: .vertical)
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
            .navigationTitle("STLA")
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
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    // Lock administrator context whenever STLA leaves the foreground.
                    // This is deliberately conservative: a third party may receive
                    // the unlocked device while the app is backgrounded.
                    assistant.administratorAuthenticator.lock()
                }
            }
        }
    }
}

private struct SettingsView: View {
    @Environment(.dismiss) private var dismiss
    @EnvironmentObject private var assistant: AssistantViewModel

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
    @Environment(.dismiss) private var dismiss
    @EnvironmentObject private var assistant: AssistantViewModel
    @State private var authenticating = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: assistant.administratorAuthenticator.isAuthenticated
                      ? "checkmark.shield.fill"
                      : "lock.shield")
                    .font(.system(size: 56))

                Text(assistant.administratorAuthenticator.isAuthenticated
                     ? "管理者として認証済み"
                     : "管理者認証が必要です")
                    .font(.headline)

                if !assistant.administratorAuthenticator.isAuthenticated {
                    Button(authenticating ? "認証中…" : "Face ID / 端末認証") {
                        authenticating = true
                        Task {
                            _ = await assistant.administratorAuthenticator.authenticate()
                            authenticating = false
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(authenticating)
                } else {
                    Button("声を登録") {
                        Task {
                            _ = await assistant.administratorAuthenticator.enrollAdministratorVoice()
                        }
                    }
                    .buttonStyle(.borderedProminent)

                    if assistant.administratorAuthenticator.voiceIdentityManager.isEnrolled {
                        Button("声で管理者確認") {
                            Task {
                                _ = await assistant.administratorAuthenticator.authenticateByVoice()
                            }
                        }
                        .buttonStyle(.bordered)

                        Button("登録した声を削除", role: .destructive) {
                            assistant.administratorAuthenticator.removeVoiceEnrollment()
                        }
                    }

                    if let errorMessage = assistant.administratorAuthenticator.errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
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

private struct MessageBubble: View {
    let message: AssistantMessage

    var body: some View {
        HStack {
            if message.role == .assistant {
                Text(message.text)
                    .padding(12)
                    .background(.thinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                Spacer(minLength: 40)
            } else if message.role == .system {
                Text(message.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Spacer(minLength: 40)
            } else {
                Spacer(minLength: 40)
                Text(message.text)
                    .padding(12)
                    .background(Color.accentColor.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }
        }
    }
}
