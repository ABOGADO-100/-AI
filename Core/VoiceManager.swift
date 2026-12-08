import AVFoundation
import CoreLocation
import Foundation
import Combine

@MainActor
final class VoiceManager: ObservableObject {
    @Published var isVoiceEnabled = false
    @Published var selectedGender: VoiceGender = .female
    var speechEnvironmentDescription: String {
        if !isVoiceEnabled { return "音声出力はOFFです" }
        if contextSettings.isWithinSchoolQuietHours() { return "授業時間帯のため音声を停止しています" }
        if contextSettings.publicPlaceQuietMode { return "手動静音モード中です" }
        if contextSettings.locationAwarenessEnabled && environmentMonitor.shouldSuppressSpeech {
            return "移動中と判定したため音声を控えています"
        }
        return environmentMonitor.statusDescription
    }

    var shouldSuppressAllProactivePrompts: Bool {
        contextSettings.isWithinSchoolQuietHours()
    }

    var canSpeakNow: Bool {
        guard isVoiceEnabled else { return false }
        guard !contextSettings.isWithinSchoolQuietHours() else { return false }
        guard !contextSettings.publicPlaceQuietMode else { return false }
        guard !(contextSettings.locationAwarenessEnabled && environmentMonitor.shouldSuppressSpeech) else { return false }
        return true
    }

    func canSpeakProactively(appIsForeground: Bool, isListening: Bool, now: Date = .now) -> Bool {
        SpeechContextPolicy.canSpeakProactively(
            appIsForeground: appIsForeground,
            isListening: isListening,
            voiceEnabled: isVoiceEnabled,
            schoolQuietHours: contextSettings.isWithinSchoolQuietHours(now: now),
            manualQuietMode: contextSettings.publicPlaceQuietMode,
            locationAwarenessEnabled: contextSettings.locationAwarenessEnabled,
            speed: environmentMonitor.latestSpeed,
            locationTimestamp: environmentMonitor.latestLocationTimestamp,
            now: now
        )
    }

    @Published var contextSettings = VoiceSettings()
    private let synthesizer = AVSpeechSynthesizer()
    private let environmentMonitor = SpeechEnvironmentMonitor()
    private var settingsObservation: AnyCancellable?

    init() {
        isVoiceEnabled = contextSettings.isEnabled
        selectedGender = contextSettings.gender
        settingsObservation = contextSettings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.canSpeakNow else { return }
                    self.stop()
                }
            }
        environmentMonitor.onLocationUpdate = { [weak self] in
            guard let self, !self.canSpeakNow else { return }
            self.stop()
        }
    }

    func setVoiceEnabled(_ enabled: Bool) {
        isVoiceEnabled = enabled
        contextSettings.isEnabled = enabled
        if !enabled {
            stop()
        }
    }

    func setGender(_ gender: VoiceGender) {
        selectedGender = gender
        contextSettings.gender = gender
    }

    func setLocationAwarenessEnabled(_ enabled: Bool) {
        contextSettings.locationAwarenessEnabled = enabled
        if enabled {
            environmentMonitor.start()
        } else {
            environmentMonitor.stop()
        }
    }

    func requestLocationPermissionIfNeeded() {
        environmentMonitor.start()
    }

    func speak(_ text: String) {
        guard isVoiceEnabled else { return }

        guard canSpeakNow else {
            stop()
            return
        }

        // Replace any queued utterance so old speech cannot overlap a newer reply.
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = 0.5
        utterance.voice = contextSettings.preferredJapaneseVoice()
        synthesizer.speak(utterance)
    }

    /// Proactive speech has stricter checks than a user-requested spoken reply.
    /// Unknown or stale location is treated conservatively when location awareness is enabled.
    func speakProactively(_ text: String, appIsForeground: Bool, isListening: Bool) {
        guard canSpeakProactively(appIsForeground: appIsForeground, isListening: isListening) else {
            return
        }
        speak(text)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

}

@MainActor
private final class SpeechEnvironmentMonitor: NSObject, CLLocationManagerDelegate {
    private let locationManager = CLLocationManager()
    private var isEnabled = false
    var onLocationUpdate: (() -> Void)?
    private(set) var latestSpeed: CLLocationSpeed?
    private(set) var latestLocationTimestamp: Date?
    private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined

    var shouldSuppressSpeech: Bool {
        SpeechContextPolicy.shouldSuppressForMovement(
            speed: latestSpeed,
            locationTimestamp: latestLocationTimestamp,
            now: .now
        )
    }

    var statusDescription: String {
        switch authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            if shouldSuppressSpeech {
                return "移動中のため音声を控えます"
            }
            return "位置情報による移動状況を確認中"
        case .denied, .restricted:
            return "位置情報は無効です（授業時間・手動静音設定は有効）"
        case .notDetermined:
            return "位置情報の許可が必要です"
        @unknown default:
            return "位置情報の状態を確認できません"
        }
    }

    override init() {
        super.init()
        authorizationStatus = locationManager.authorizationStatus
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        locationManager.distanceFilter = 25
        locationManager.pausesLocationUpdatesAutomatically = true
        locationManager.allowsBackgroundLocationUpdates = false
    }

    func start() {
        isEnabled = true
        authorizationStatus = locationManager.authorizationStatus
        switch authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            locationManager.startUpdatingLocation()
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            latestSpeed = nil
            latestLocationTimestamp = nil
        @unknown default:
            latestSpeed = nil
            latestLocationTimestamp = nil
        }
    }

    func stop() {
        isEnabled = false
        locationManager.stopUpdatingLocation()
        latestSpeed = nil
        latestLocationTimestamp = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let authorizationStatusRawValue = manager.authorizationStatus.rawValue
        Task { @MainActor [weak self] in
            guard let authorizationStatus = CLAuthorizationStatus(rawValue: authorizationStatusRawValue) else {
                return
            }
            self?.handleAuthorizationChange(authorizationStatus)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }

        let speed = location.speed
        let horizontalAccuracy = location.horizontalAccuracy
        let timestamp = location.timestamp

        Task { @MainActor [weak self] in
            self?.handleLocationUpdate(
                speed: speed,
                horizontalAccuracy: horizontalAccuracy,
                timestamp: timestamp
            )
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.latestSpeed = nil
            self?.latestLocationTimestamp = nil
            self?.onLocationUpdate?()
        }
    }

    private func handleAuthorizationChange(_ status: CLAuthorizationStatus) {
        authorizationStatus = status
        if isEnabled && (status == .authorizedAlways || status == .authorizedWhenInUse) {
            locationManager.startUpdatingLocation()
        } else {
            locationManager.stopUpdatingLocation()
            latestSpeed = nil
            latestLocationTimestamp = nil
        }
    }

    private func handleLocationUpdate(
        speed: CLLocationSpeed,
        horizontalAccuracy: CLLocationAccuracy,
        timestamp: Date
    ) {
        // Do not use a low-quality fix to decide whether unsolicited audio is safe.
        guard horizontalAccuracy >= 0,
              horizontalAccuracy <= 200,
              abs(timestamp.timeIntervalSinceNow) < 30 else { return }

        latestSpeed = speed >= 0 ? speed : nil
        latestLocationTimestamp = timestamp
        onLocationUpdate?()
    }
}
