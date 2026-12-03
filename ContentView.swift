import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var assistant: AssistantViewModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(assistant.messages) { message in
                            MessageBubble(message: message)
                        }
                    }
                    .padding()
                }

                Divider()

                HStack(spacing: 8) {
                    TextField("STLAに話しかける", text: $assistant.inputText, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)

                    Button {
                        assistant.send()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 30))
                    }
                    .disabled(assistant.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || assistant.isProcessing)
                }
                .padding()
            }
            .navigationTitle("STLA")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Toggle("音声", isOn: $assistant.voiceManager.isVoiceEnabled)
                        .labelsHidden()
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
