import Foundation
import Translation

@MainActor
final class TranslationManager: ObservableObject {
    @Published var sourceLanguage = TranslationLanguage.auto
    @Published var targetLanguage = TranslationLanguage.japanese
    @Published var inputText = ""
    @Published var translatedText = ""
    @Published var isTranslating = false
    @Published var errorMessage: String?

    var configuration: TranslationSession.Configuration {
        TranslationSession.Configuration(
            source: sourceLanguage.localeLanguage,
            target: targetLanguage.localeLanguage,
            preferredStrategy: .highFidelity
        )
    }

    func setResult(_ text: String) {
        translatedText = text
        errorMessage = nil
        isTranslating = false
    }

    func setError(_ error: Error) {
        translatedText = ""
        errorMessage = error.localizedDescription
        isTranslating = false
    }

    func reset() {
        inputText = ""
        translatedText = ""
        errorMessage = nil
        isTranslating = false
    }
}

enum TranslationLanguage: String, CaseIterable, Identifiable {
    case auto
    case japanese = "ja"
    case english = "en"
    case chineseSimplified = "zh-Hans"
    case chineseTraditional = "zh-Hant"
    case korean = "ko"
    case spanish = "es"
    case french = "fr"
    case german = "de"
    case italian = "it"
    case portuguese = "pt"
    case dutch = "nl"
    case russian = "ru"
    case ukrainian = "uk"
    case arabic = "ar"
    case turkish = "tr"
    case thai = "th"
    case vietnamese = "vi"
    case indonesian = "id"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "自動判定"
        case .japanese: return "日本語"
        case .english: return "英語"
        case .chineseSimplified: return "中国語（簡体字）"
        case .chineseTraditional: return "中国語（繁体字）"
        case .korean: return "韓国語"
        case .spanish: return "スペイン語"
        case .french: return "フランス語"
        case .german: return "ドイツ語"
        case .italian: return "イタリア語"
        case .portuguese: return "ポルトガル語"
        case .dutch: return "オランダ語"
        case .russian: return "ロシア語"
        case .ukrainian: return "ウクライナ語"
        case .arabic: return "アラビア語"
        case .turkish: return "トルコ語"
        case .thai: return "タイ語"
        case .vietnamese: return "ベトナム語"
        case .indonesian: return "インドネシア語"
        }
    }

    var localeLanguage: Locale.Language? {
        switch self {
        case .auto:
            return nil
        default:
            return Locale.Language(identifier: rawValue)
        }
    }
}
