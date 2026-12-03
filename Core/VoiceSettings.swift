import AVFoundation
import Foundation

enum VoiceGender: String, CaseIterable, Identifiable {
    case female
    case male

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .female: return "女性"
        case .male: return "男性"
        }
    }
}

@MainActor
final class VoiceSettings: ObservableObject {
    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Keys.enabled) }
    }

    @Published var gender: VoiceGender {
        didSet { UserDefaults.standard.set(gender.rawValue, forKey: Keys.gender) }
    }

    init() {
        isEnabled = UserDefaults.standard.object(forKey: Keys.enabled) as? Bool ?? false
        gender = VoiceGender(rawValue: UserDefaults.standard.string(forKey: Keys.gender) ?? "") ?? .female
    }

    func preferredJapaneseVoice() -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "ja-JP" }

        switch gender {
        case .female:
            return voices.first(where: { $0.name.localizedCaseInsensitiveContains("female") })
                ?? voices.first
        case .male:
            return voices.first(where: { $0.name.localizedCaseInsensitiveContains("male") })
                ?? voices.last
        }
    }

    private enum Keys {
        static let enabled = "STLA.voice.enabled"
        static let gender = "STLA.voice.gender"
    }
}
