import Foundation

/// Pure, deterministic rules for deciding when STLA may speak.
/// This type intentionally has no access to location services, audio, or persistent storage.
enum SpeechContextPolicy {
    static let movementThresholdMetersPerSecond = 1.6
    static let maximumLocationAge: TimeInterval = 120
    static let allowedFutureClockSkew: TimeInterval = 30

    enum ProactiveSpeechDecision: Equatable {
        case allow
        case appNotForeground
        case voiceDisabled
        case schoolQuietHours
        case manualQuietMode
        case microphoneInUse
        case locationUnavailable
        case moving
        case offlineFastTravel

        var explanation: String {
            switch self {
            case .allow: return "話しかけてもよい状態です"
            case .appNotForeground: return "アプリが前面にないため待機中です"
            case .voiceDisabled: return "音声出力がオフです"
            case .schoolQuietHours: return "授業時間帯のため静かにしています"
            case .manualQuietMode: return "手動静音モード中です"
            case .microphoneInUse: return "音声入力中のため待機しています"
            case .locationUnavailable: return "周囲の状況を確認できないため、話しかけを控えています"
            case .moving: return "移動中と判断したため、話しかけを控えています"
            case .offlineFastTravel: return "通信が不安定な高速移動中のため、話しかけを控えています"
            }
        }

        var isAllowed: Bool { self == .allow }
    }

    /// A transient, deterministic assessment. It stores no location or activity history.
    static func assessProactiveSpeech(
        appIsForeground: Bool,
        isListening: Bool,
        voiceEnabled: Bool,
        schoolQuietHours: Bool,
        manualQuietMode: Bool,
        locationAwarenessEnabled: Bool,
        speed: Double?,
        locationTimestamp: Date?,
        networkAvailable: Bool,
        now: Date
    ) -> ProactiveSpeechDecision {
        guard appIsForeground else { return .appNotForeground }
        guard voiceEnabled else { return .voiceDisabled }
        guard !schoolQuietHours else { return .schoolQuietHours }
        guard !manualQuietMode else { return .manualQuietMode }
        guard !isListening else { return .microphoneInUse }

        if locationAwarenessEnabled {
            guard isLocationFresh(timestamp: locationTimestamp, now: now) else {
                return .locationUnavailable
            }
            if shouldSuppressProactivePromptDuringOfflineFastTravel(
                speed: speed,
                locationTimestamp: locationTimestamp,
                networkAvailable: networkAvailable,
                now: now
            ) {
                return .offlineFastTravel
            }
            if shouldSuppressForMovement(
                speed: speed,
                locationTimestamp: locationTimestamp,
                now: now
            ) {
                return .moving
            }
        }
        return .allow
    }

    static func isLocationFresh(
        timestamp: Date?,
        now: Date,
        maximumAge: TimeInterval = maximumLocationAge
    ) -> Bool {
        guard let timestamp else { return false }
        let age = now.timeIntervalSince(timestamp)
        return age >= -allowedFutureClockSkew && age <= maximumAge
    }

    static func shouldSuppressForMovement(
        speed: Double?,
        locationTimestamp: Date?,
        now: Date,
        threshold: Double = movementThresholdMetersPerSecond
    ) -> Bool {
        guard isLocationFresh(timestamp: locationTimestamp, now: now),
              let speed,
              speed.isFinite,
              speed >= threshold else { return false }
        return true
    }

    static func shouldSuppressProactivePromptDuringOfflineFastTravel(
        speed: Double?,
        locationTimestamp: Date?,
        networkAvailable: Bool,
        now: Date,
        threshold: Double = LocationSafetyPolicy.fastTravelThresholdMetersPerSecond
    ) -> Bool {
        LocationSafetyPolicy.shouldSuppressProactivePromptDuringOfflineFastTravel(
            speed: speed,
            locationTimestamp: locationTimestamp,
            networkAvailable: networkAvailable,
            now: now,
            threshold: threshold
        )
    }

    static func isWithinSchoolQuietHours(
        now: Date,
        calendar: Calendar,
        enabled: Bool,
        startMinutes: Int,
        endMinutes: Int
    ) -> Bool {
        guard enabled else { return false }
        let weekday = calendar.component(.weekday, from: now)
        guard (2...6).contains(weekday) else { return false }

        let components = calendar.dateComponents([.hour, .minute], from: now)
        let current = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        let start = min(max(startMinutes, 0), 1_439)
        let end = min(max(endMinutes, 0), 1_439)

        if start <= end {
            return current >= start && current < end
        }
        return current >= start || current < end
    }

    static func canSpeakProactively(
        appIsForeground: Bool,
        isListening: Bool,
        voiceEnabled: Bool,
        schoolQuietHours: Bool,
        manualQuietMode: Bool,
        locationAwarenessEnabled: Bool,
        speed: Double?,
        locationTimestamp: Date?,
        now: Date
    ) -> Bool {
        guard appIsForeground,
              !isListening,
              voiceEnabled,
              !schoolQuietHours,
              !manualQuietMode,
              !shouldSuppressForMovement(
                speed: speed,
                locationTimestamp: locationTimestamp,
                now: now
              ) else { return false }

        // Proactive audio is more conservative than user-requested replies:
        // if location awareness is enabled but the location is unknown/stale,
        // do not interrupt the user with unsolicited speech.
        if locationAwarenessEnabled && !isLocationFresh(timestamp: locationTimestamp, now: now) {
            return false
        }
        return true
    }
}

/// Conservative trigger for asking an already-authenticated administrator to
/// re-confirm after foreground speech input. A transcript and multiple complete
/// windows are required; one uncertain/noisy window is not enough by itself.
enum VoiceMismatchPolicy {
    static func shouldRequestAdministratorReconfirmation(
        isAdministratorAuthenticated: Bool,
        transcriptHasContent: Bool,
        completedWindowCount: Int,
        nonAdministratorWindowCount: Int,
        distinctRegisteredSpeakerCount: Int
    ) -> Bool {
        guard isAdministratorAuthenticated,
              transcriptHasContent,
              completedWindowCount >= 2 else {
            return false
        }

        return nonAdministratorWindowCount >= 2
            || distinctRegisteredSpeakerCount > 1
            || (completedWindowCount >= 3 && nonAdministratorWindowCount >= 1)
    }
}
