import SwiftUI
import Translation

struct TranslationView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var translator = TranslationManager()
    @State private var configuration = TranslationSession.Configuration(
        source: nil,
        target: Locale.Language(identifier: "ja"),
        preferredStrategy: .highFidelity
    )

    var body: some View {
        NavigationStack {
            Form {
                Section("翻訳方向") {
                    Picker("元の言語", selection: $translator.sourceLanguage) {
                        ForEach(TranslationLanguage.allCases) { language in
                            Text(language.displayName).tag(language)
                        }
                    }
                    .onChange(of: translator.sourceLanguage) { _, _ in
                        configuration = translator.configuration
                    }

                    Picker("翻訳先", selection: $translator.targetLanguage) {
                        ForEach(TranslationLanguage.allCases.filter { $0 != .auto }) { language in
                            Text(language.displayName).tag(language)
                        }
                    }
                    .onChange(of: translator.targetLanguage) { _, _ in
                        configuration = translator.configuration
                    }

                    Text("標準の翻訳先は日本語です。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("翻訳する文章") {
                    TextEditor(text: $translator.inputText)
                        .frame(minHeight: 150)

                    Button {
                        translator.isTranslating = true
                        translator.errorMessage = nil
                        configuration = translator.configuration
                    } label: {
                        HStack {
                            Spacer()
                            if translator.isTranslating {
                                ProgressView()
                            } else {
                                Image(systemName: "character.book.closed")
                                Text("翻訳する")
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        translator.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || translator.isTranslating
                    )
                }

                Section("翻訳結果") {
                    if translator.translatedText.isEmpty {
                        Text("ここに翻訳結果が表示されます。")
                            .foregroundStyle(.secondary)
                    } else {
                        Text(translator.translatedText)
                            .textSelection(.enabled)
                    }

                    if let errorMessage = translator.errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("翻訳")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("閉じる") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("クリア") {
                        translator.reset()
                    }
                    .disabled(
                        translator.inputText.isEmpty &&
                        translator.translatedText.isEmpty
                    )
                }
            }
            .translationTask(configuration) { session in
                guard translator.isTranslating else { return }

                do {
                    let response = try await session.translate(translator.inputText)
                    translator.setResult(response.targetText)
                } catch {
                    translator.setError(error)
                }
            }
        }
    }
}
