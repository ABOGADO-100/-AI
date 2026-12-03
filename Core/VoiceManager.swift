import AVFoundation
import Foundation

@MainActor
final class VoiceManager: ObservableObject {
    @Published var isVoiceEnabled = false
    @Published var selectedGender: VoiceGender = .female

    private let synthesizer = AVSpeechSynthesizer()
    private let settings = VoiceSettings()

    init() {
        isVoiceEnabled = settings.isEnabled
        selectedGender = settings.gender
    }

    func setVoiceEnabled(_ enabled: Bool) {
        isVoiceEnabled = enabled
        settings.isEnabled = enabled
        if !enabled {
            stop()
        }
    }

    func setGender(_ gender: VoiceGender) {
        selectedGender = gender
        settings.gender = gender
    }

    func speak(_ text: String) {
        guard isVoiceEnabled else { return }

        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = 0.5
        utterance.voice = settings.preferredJapaneseVoice()
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}
