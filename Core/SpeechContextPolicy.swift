import Foundation

/// Pure, deterministic rules for deciding when STLA may speak.
/// This type intentionally has no access to location services, audio, or persistent storage.
enum SpeechContextPolicy {
    static let movementThresholdMetersPerSecond = 1.6
    static let maximumLocationAge: TimeInterval = 120
    static let allowedFutureClockSkew: TimeInterval = 30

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
