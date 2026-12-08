import AVFoundation
import CoreLocation
import Foundation
import Combine
import UIKit

@MainActor
final class VoiceManager: ObservableObject {
    @Published var isVoiceEnabled = false
    @Published var selectedGender: VoiceGender = .female
    @Published private(set) var locationSnapshot: LocationSharePayload?

    private var appIsInForeground = false

    var locationStatusDescription: String {
        environmentMonitor.statusDescription
    }

    var locationSamplingDescription: String {
        environmentMonitor.samplingDescription
    }

    func setEmergencyLocationMode(_ enabled: Bool) {
        environmentMonitor.setEmergencyLocationMode(enabled)
    }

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
        guard appIsInForeground,
              isVoiceEnabled,
              !contextSettings.isWithinSchoolQuietHours(),
              !contextSettings.publicPlaceQuietMode,
              !(contextSettings.locationAwarenessEnabled && environmentMonitor.shouldSuppressSpeech) else {
            return false
        }
        return true
    }

    func shouldSuppressProactivePromptDuringOfflineFastTravel(
        networkAvailable: Bool,
        now: Date = .now
    ) -> Bool {
        guard contextSettings.locationAwarenessEnabled else { return false }
        return SpeechContextPolicy.shouldSuppressProactivePromptDuringOfflineFastTravel(
            speed: environmentMonitor.latestSpeed,
            locationTimestamp: environmentMonitor.latestLocationTimestamp,
            networkAvailable: networkAvailable,
            now: now
        )
    }

    func proactiveSpeechDecision(
        appIsForeground: Bool,
        isListening: Bool,
        networkAvailable: Bool,
        now: Date = .now
    ) -> SpeechContextPolicy.ProactiveSpeechDecision {
        SpeechContextPolicy.assessProactiveSpeech(
            appIsForeground: appIsForeground,
            isListening: isListening,
            voiceEnabled: isVoiceEnabled,
            schoolQuietHours: contextSettings.isWithinSchoolQuietHours(now: now),
            manualQuietMode: contextSettings.publicPlaceQuietMode,
            locationAwarenessEnabled: contextSettings.locationAwarenessEnabled,
            speed: environmentMonitor.latestSpeed,
            locationTimestamp: environmentMonitor.latestLocationTimestamp,
            networkAvailable: networkAvailable,
            now: now
        )
    }

    func canSpeakProactively(
        appIsForeground: Bool,
        isListening: Bool,
        networkAvailable: Bool = true,
        now: Date = .now
    ) -> Bool {
        proactiveSpeechDecision(
            appIsForeground: appIsForeground,
            isListening: isListening,
            networkAvailable: networkAvailable,
            now: now
        ).isAllowed
    }

    @Published var contextSettings = VoiceSettings()
    private let synthesizer = AVSpeechSynthesizer()
    private let environmentMonitor = SpeechEnvironmentMonitor()
    private var settingsObservation: AnyCancellable?

    init() {
        isVoiceEnabled = contextSettings.isEnabled
        selectedGender = contextSettings.gender
        environmentMonitor.onLocationUpdate = { [weak self] in
            guard let self else { return }
            locationSnapshot = environmentMonitor.latestLocationSnapshot
            if !canSpeakNow {
                stop()
            }
        }
        environmentMonitor.setEnabled(contextSettings.locationAwarenessEnabled)

        settingsObservation = contextSettings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.canSpeakNow else { return }
                    self.stop()
                }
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

    /// Location collection is strictly tied to the visible foreground lifecycle.
    func setAppIsActive(_ active: Bool) {
        appIsInForeground = active
        environmentMonitor.setForegroundActive(active)
    }

    func setLocationAwarenessEnabled(_ enabled: Bool) {
        contextSettings.locationAwarenessEnabled = enabled
        environmentMonitor.setEnabled(enabled)
        if !enabled {
            locationSnapshot = nil
        }
    }

    func requestLocationPermissionIfNeeded() {
        environmentMonitor.setEnabled(true)
        environmentMonitor.setForegroundActive(appIsInForeground)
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

    /// Proactive speech has stricter checks than user-requested spoken replies.
    func speakProactively(
        _ text: String,
        appIsForeground: Bool,
        isListening: Bool,
        networkAvailable: Bool
    ) {
        guard canSpeakProactively(
            appIsForeground: appIsForeground,
            isListening: isListening,
            networkAvailable: networkAvailable
        ) else {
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
    private var isForegroundActive = false
    private var isUpdatingLocation = false
    private var isEmergencyLocationMode = false
    private var batteryMonitoringWasEnabled = false
    private var managesBatteryMonitoring = false
    private var batteryObservers: [NSObjectProtocol] = []
    private(set) var samplingMode: LocationSamplingMode = .standard
    var onLocationUpdate: (() -> Void)?
    private(set) var latestSpeed: CLLocationSpeed?
    private(set) var latestLocationTimestamp: Date?
    private(set) var latestLocationSnapshot: LocationSharePayload?
    private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined

    var shouldSuppressSpeech: Bool {
        SpeechContextPolicy.shouldSuppressForMovement(
            speed: latestSpeed,
            locationTimestamp: latestLocationTimestamp,
            now: .now
        )
    }

    var samplingDescription: String {
        switch samplingMode {
        case .standard:
            return "通常の位置情報精度で更新しています。"
        case .batterySaver:
            return "バッテリー残量が少ないため、通常時の位置情報更新を控えめにしています。緊急画面では高精度に切り替わります。"
        case .emergency:
            return "緊急画面の表示中は位置情報を高精度で更新しています。"
        }
    }

    var statusDescription: String {
        switch authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            guard isEnabled else { return "位置情報の利用はOFFです" }
            guard isForegroundActive else { return "アプリが前面にある間だけ位置情報を更新します" }
            if let latestLocationSnapshot {
                return latestLocationSnapshot.isFresh()
                    ? "現在地を前面表示中に更新しています（履歴は保存しません）"
                    : "最後の位置情報が古くなっています。現在地を再取得中です"
            }
            return "現在地を取得しています"
        case .denied, .restricted:
            return "位置情報が許可されていません。iPhoneの設定を確認してください"
        case .notDetermined:
            return "アプリを開いている間だけ位置情報を利用します"
        @unknown default:
            return "位置情報の状態を確認できません"
        }
    }

    override init() {
        super.init()
        authorizationStatus = locationManager.authorizationStatus
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        locationManager.distanceFilter = 10
        // Let iOS pause GPS work when stationary; foreground-only collection remains enforced.
        locationManager.pausesLocationUpdatesAutomatically = true
        locationManager.allowsBackgroundLocationUpdates = false

        let batteryNotifications = [
            UIDevice.batteryLevelDidChangeNotification,
            UIDevice.batteryStateDidChangeNotification
        ]
        batteryObservers = batteryNotifications.map { notification in
            NotificationCenter.default.addObserver(
                forName: notification,
                object: UIDevice.current,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.applyLocationSamplingConfiguration()
                }
            }
        }
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if !enabled {
            latestSpeed = nil
            latestLocationTimestamp = nil
            latestLocationSnapshot = nil
        }
        reconcileTracking()
        onLocationUpdate?()
    }

    func setForegroundActive(_ active: Bool) {
        isForegroundActive = active
        if !active {
            // Drop the last coordinate on leaving the foreground. A fix from
            // before a background interval must never be shown as current.
            latestSpeed = nil
            latestLocationTimestamp = nil
            latestLocationSnapshot = nil
        }
        reconcileTracking()
    }

    func setEmergencyLocationMode(_ enabled: Bool) {
        guard isEmergencyLocationMode != enabled else { return }
        isEmergencyLocationMode = enabled
        applyLocationSamplingConfiguration()

        if enabled && isEnabled && isForegroundActive
            && (authorizationStatus == .authorizedAlways || authorizationStatus == .authorizedWhenInUse) {
            locationManager.requestLocation()
        }
    }

    private func setBatteryMonitoringEnabled(_ enabled: Bool) {
        if enabled {
            guard !managesBatteryMonitoring else { return }
            batteryMonitoringWasEnabled = UIDevice.current.isBatteryMonitoringEnabled
            if !batteryMonitoringWasEnabled {
                UIDevice.current.isBatteryMonitoringEnabled = true
            }
            managesBatteryMonitoring = true
        } else {
            guard managesBatteryMonitoring else { return }
            if !batteryMonitoringWasEnabled {
                UIDevice.current.isBatteryMonitoringEnabled = false
            }
            managesBatteryMonitoring = false
        }
    }

    private func applyLocationSamplingConfiguration() {
        guard isEnabled && isForegroundActive else { return }
        let device = UIDevice.current
        let level = device.batteryLevel
        let batteryLevel = level >= 0 ? Double(level) : nil
        let isCharging = device.batteryState == .charging || device.batteryState == .full
        let nextMode = LocationSafetyPolicy.locationSamplingMode(
            batteryLevel: batteryLevel,
            isCharging: isCharging,
            emergencyMode: isEmergencyLocationMode
        )
        guard nextMode != samplingMode else { return }
        samplingMode = nextMode

        switch nextMode {
        case .standard:
            locationManager.pausesLocationUpdatesAutomatically = true
            locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            locationManager.distanceFilter = 10
        case .batterySaver:
            locationManager.pausesLocationUpdatesAutomatically = true
            locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            locationManager.distanceFilter = 100
        case .emergency:
            // Do not let iOS suspend GPS updates while the emergency panel is visible.
            locationManager.pausesLocationUpdatesAutomatically = false
            locationManager.desiredAccuracy = kCLLocationAccuracyBest
            locationManager.distanceFilter = kCLDistanceFilterNone
        }
    }

    private func reconcileTracking() {
        setBatteryMonitoringEnabled(isEnabled && isForegroundActive)
        guard isEnabled && isForegroundActive else {
            stopLocationUpdates()
            latestSpeed = nil
            latestLocationTimestamp = nil
            onLocationUpdate?()
            return
        }

        authorizationStatus = locationManager.authorizationStatus
        switch authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            applyLocationSamplingConfiguration()
            if !isUpdatingLocation {
                locationManager.startUpdatingLocation()
                isUpdatingLocation = true
            }
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            stopLocationUpdates()
            latestSpeed = nil
            latestLocationTimestamp = nil
            latestLocationSnapshot = nil
            onLocationUpdate?()
        @unknown default:
            stopLocationUpdates()
            latestSpeed = nil
            latestLocationTimestamp = nil
            onLocationUpdate?()
        }
    }

    private func stopLocationUpdates() {
        guard isUpdatingLocation else { return }
        locationManager.stopUpdatingLocation()
        isUpdatingLocation = false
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

        let latitude = location.coordinate.latitude
        let longitude = location.coordinate.longitude
        let horizontalAccuracy = location.horizontalAccuracy
        let timestamp = location.timestamp
        let speed = location.speed

        Task { @MainActor [weak self] in
            self?.handleLocationUpdate(
                latitude: latitude,
                longitude: longitude,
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
        reconcileTracking()
        onLocationUpdate?()
    }

    private func handleLocationUpdate(
        latitude: CLLocationDegrees,
        longitude: CLLocationDegrees,
        speed: CLLocationSpeed,
        horizontalAccuracy: CLLocationAccuracy,
        timestamp: Date
    ) {
        guard isEnabled,
              isForegroundActive,
              LocationSafetyPolicy.acceptsFix(
            latitude: latitude,
            longitude: longitude,
            horizontalAccuracyMeters: horizontalAccuracy,
            timestamp: timestamp,
            now: .now
        ) else { return }

        latestSpeed = speed >= 0 && speed.isFinite ? speed : nil
        latestLocationTimestamp = timestamp
        latestLocationSnapshot = LocationSharePayload(
            latitude: latitude,
            longitude: longitude,
            horizontalAccuracyMeters: horizontalAccuracy,
            timestamp: timestamp
        )
        onLocationUpdate?()
    }
}
