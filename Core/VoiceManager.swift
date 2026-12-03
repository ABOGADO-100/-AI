import AVFoundation
import Foundation

@MainActor
final class VoiceManager: ObservableObject {
    @Published var isVoiceEnabled = false

    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ text: String) {
        guard isVoiceEnabled else { return }

        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = 0.5
        utterance.voice = AVSpeechSynthesisVoice(language: "ja-JP")
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}
