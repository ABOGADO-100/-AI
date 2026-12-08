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

    @Published var locationAwarenessEnabled: Bool {
        didSet { UserDefaults.standard.set(locationAwarenessEnabled, forKey: Keys.locationAwareness) }
    }

    @Published var publicPlaceQuietMode: Bool {
        didSet { UserDefaults.standard.set(publicPlaceQuietMode, forKey: Keys.publicQuiet) }
    }

    @Published var schoolQuietHoursEnabled: Bool {
        didSet { UserDefaults.standard.set(schoolQuietHoursEnabled, forKey: Keys.schoolQuiet) }
    }

    @Published var schoolQuietStartMinutes: Int {
        didSet {
            let normalized = Self.clampedMinutes(schoolQuietStartMinutes)
            if schoolQuietStartMinutes != normalized {
                schoolQuietStartMinutes = normalized
                return
            }
            UserDefaults.standard.set(normalized, forKey: Keys.schoolStart)
        }
    }

    @Published var schoolQuietEndMinutes: Int {
        didSet {
            let normalized = Self.clampedMinutes(schoolQuietEndMinutes)
            if schoolQuietEndMinutes != normalized {
                schoolQuietEndMinutes = normalized
                return
            }
            UserDefaults.standard.set(normalized, forKey: Keys.schoolEnd)
        }
    }

    init() {
        let defaults = UserDefaults.standard
        isEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? false
        gender = VoiceGender(rawValue: defaults.string(forKey: Keys.gender) ?? "") ?? .female
        locationAwarenessEnabled = defaults.object(forKey: Keys.locationAwareness) as? Bool ?? true
        publicPlaceQuietMode = defaults.object(forKey: Keys.publicQuiet) as? Bool ?? false
        schoolQuietHoursEnabled = defaults.object(forKey: Keys.schoolQuiet) as? Bool ?? true
        schoolQuietStartMinutes = Self.clampedMinutes(
            defaults.object(forKey: Keys.schoolStart) as? Int ?? (8 * 60 + 30)
        )
        schoolQuietEndMinutes = Self.clampedMinutes(
            defaults.object(forKey: Keys.schoolEnd) as? Int ?? (16 * 60)
        )
    }

    private static func clampedMinutes(_ value: Int) -> Int {
        min(max(value, 0), 1_439)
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

    func isWithinSchoolQuietHours(now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard schoolQuietHoursEnabled else { return false }
        let weekday = calendar.component(.weekday, from: now)
        guard (2...6).contains(weekday) else { return false }

        let components = calendar.dateComponents([.hour, .minute], from: now)
        let current = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        if schoolQuietStartMinutes <= schoolQuietEndMinutes {
            return current >= schoolQuietStartMinutes && current < schoolQuietEndMinutes
        }
        return current >= schoolQuietStartMinutes || current < schoolQuietEndMinutes
    }

    private enum Keys {
        static let enabled = "STLA.voice.enabled"
        static let gender = "STLA.voice.gender"
        static let locationAwareness = "STLA.voice.locationAwareness"
        static let publicQuiet = "STLA.voice.publicPlaceQuiet"
        static let schoolQuiet = "STLA.voice.schoolQuietHours"
        static let schoolStart = "STLA.voice.schoolQuietStartMinutes"
        static let schoolEnd = "STLA.voice.schoolQuietEndMinutes"
    }
}
