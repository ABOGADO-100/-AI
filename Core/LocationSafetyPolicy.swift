import Foundation

enum LocationSamplingMode: Equatable {
    case standard
    case batterySaver
    case emergency
}

/// Coordinates are kept in memory only. This value is never written to a file.
struct LocationSharePayload: Equatable {
    let latitude: Double
    let longitude: Double
    let horizontalAccuracyMeters: Double
    let timestamp: Date

    var coordinateText: String {
        String(
            format: "%.6f, %.6f",
            locale: Locale(identifier: "en_US_POSIX"),
            latitude,
            longitude
        )
    }

    var appleMapsURL: URL? {
        guard latitude.isFinite,
              longitude.isFinite,
              (-90.0...90.0).contains(latitude),
              (-180.0...180.0).contains(longitude),
              var components = URLComponents(string: "https://maps.apple.com/") else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(
                name: "ll",
                value: String(
                    format: "%.6f,%.6f",
                    locale: Locale(identifier: "en_US_POSIX"),
                    latitude,
                    longitude
                )
            )
        ]
        return components.url
    }

    var shareText: String {
        let accuracy = horizontalAccuracyMeters.isFinite
            ? "約±\(Int(horizontalAccuracyMeters.rounded()))m"
            : "精度不明"
        let mapLine = appleMapsURL.map { "\n地図: \($0.absoluteString)" } ?? ""
        return """
        現在地の座標: \(coordinateText)
        取得時刻: \(timestamp.formatted(date: .numeric, time: .shortened))
        位置精度の目安: \(accuracy)
        ※位置情報は取得時点のものです。移動中は現在地が変わっている場合があります。\(mapLine)
        """
    }

    func isFresh(now: Date = .now) -> Bool {
        LocationSafetyPolicy.isFresh(timestamp: timestamp, now: now)
    }
}

enum LocationSafetyPolicy {
    static let maximumAcceptedAccuracyMeters = 200.0
    static let maximumFreshLocationAge: TimeInterval = 120
    static let allowedFutureClockSkew: TimeInterval = 30
    static let fastTravelThresholdMetersPerSecond = 8.0
    static let lowPowerBatteryThreshold = 0.20

    /// Battery conservation applies only to ordinary foreground use.
    /// Opening the emergency screen always restores the most accurate mode.
    static func locationSamplingMode(
        batteryLevel: Double?,
        isCharging: Bool,
        emergencyMode: Bool
    ) -> LocationSamplingMode {
        guard !emergencyMode else { return .emergency }
        guard !isCharging,
              let batteryLevel,
              batteryLevel.isFinite,
              (0.0...1.0).contains(batteryLevel),
              batteryLevel <= lowPowerBatteryThreshold else {
            return .standard
        }
        return .batterySaver
    }

    static func acceptsFix(
        latitude: Double,
        longitude: Double,
        horizontalAccuracyMeters: Double,
        timestamp: Date,
        now: Date
    ) -> Bool {
        guard latitude.isFinite,
              longitude.isFinite,
              (-90.0...90.0).contains(latitude),
              (-180.0...180.0).contains(longitude),
              horizontalAccuracyMeters.isFinite,
              horizontalAccuracyMeters >= 0,
              horizontalAccuracyMeters <= maximumAcceptedAccuracyMeters else {
            return false
        }
        let age = now.timeIntervalSince(timestamp)
        return age >= -allowedFutureClockSkew && age <= maximumFreshLocationAge
    }

    static func isFresh(timestamp: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(timestamp)
        return age >= -allowedFutureClockSkew && age <= maximumFreshLocationAge
    }

    static func shouldSuppressProactivePromptDuringOfflineFastTravel(
        speed: Double?,
        locationTimestamp: Date?,
        networkAvailable: Bool,
        now: Date,
        threshold: Double = fastTravelThresholdMetersPerSecond
    ) -> Bool {
        guard !networkAvailable,
              SpeechContextPolicy.isLocationFresh(timestamp: locationTimestamp, now: now),
              let speed,
              speed.isFinite,
              speed >= threshold else {
            return false
        }
        return true
    }
}
