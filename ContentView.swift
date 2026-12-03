import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var assistant: AssistantViewModel
    @State private var showingSettings = false
    @State private var showingAdmin = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                AvatarCharacterView(state: assistant.avatarState)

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
            .task {
                _ = await assistant.speechInput.requestPermissions()
            }
        }
    }
}

private struct AvatarView: View {
    let state: AvatarState

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(.thinMaterial)
                    .frame(width: 86, height: 86)

                Image(systemName: iconName)
                    .font(.system(size: 38))
                    .symbolEffect(
                        .pulse,
                        options: .repeating,
                        isActive: state == .thinking || state == .speaking
                    )
            }

            Text(stateText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 12)
    }

    private var iconName: String {
        switch state {
        case .idle: return "sparkles"
        case .listening: return "waveform"
        case .thinking: return "brain.head.profile"
        case .speaking: return "bubble.left.and.bubble.right.fill"
        }
    }

    private var stateText: String {
        switch state {
        case .idle: return "待機中"
        case .listening: return "聞いています"
        case .thinking: return "考えています"
        case .speaking: return "話しています"
        }
    }
}

private struct SettingsView: View {
    @Environment(.dismiss) private var dismiss
    @EnvironmentObject private var assistant: AssistantViewModel

    var body: some View {
        NavigationStack {
            Form {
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
                        "\(assistant.networkStatusText)",
                        systemImage: assistant.connectivityMonitor.status.systemImage
                    )
                    Text("基本会話はローカル優先で動作します。オンライン機能は接続時だけ利用する設計です。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("記憶") {
                    Text("保存された記憶: \(assistant.memoryStore.memories.count)件")
                    Button("記憶をすべて削除", role: .destructive) {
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
