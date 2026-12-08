import AVFoundation
import Combine
import Foundation
import LocalAuthentication
import Security

enum KnownPersonRelationship: String, CaseIterable, Codable, Identifiable, Sendable {
    case friend
    case family

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .friend: return "友人"
        case .family: return "家族"
        }
    }
}

struct KnownPersonSummary: Identifiable, Equatable, Sendable {
    let id: UUID
    let displayName: String
    let relationship: KnownPersonRelationship
}

enum SpeakerRecognition: Equatable, Sendable {
    case administrator
    case knownPerson(KnownPersonSummary)
    case unknown
    case ambiguous
}

private struct StoredKnownPersonVoiceProfile: Codable {
    let id: UUID
    let displayName: String
    let relationship: KnownPersonRelationship
    let createdAt: Date
    let consentedAt: Date
    let featureVector: [Float]

    var summary: KnownPersonSummary {
        KnownPersonSummary(id: id, displayName: displayName, relationship: relationship)
    }
}

@MainActor
final class VoiceIdentityManager: ObservableObject {
    enum VoiceIdentityError: LocalizedError {
        case microphoneUnavailable
        case recordingFailed
        case profileNotEnrolled
        case keychainFailed
        case devicePasscodeRequired
        case voiceMismatch
        case invalidName
        case consentRequired
        case profileLimitReached
        case duplicateName

        var errorDescription: String? {
            switch self {
            case .microphoneUnavailable:
                return "マイクを利用できません。iPhoneの設定でSTLAのマイク許可を確認してください。"
            case .recordingFailed:
                return "声の特徴を取得できませんでした。静かな場所でもう一度試してください。"
            case .profileNotEnrolled:
                return "管理者の声がまだ登録されていません。"
            case .keychainFailed:
                return "声の特徴を端末内の安全な保存領域へ保存・削除できませんでした。"
            case .devicePasscodeRequired:
                return "声の特徴を保護するため、iPhoneにパスコードを設定してください（Face ID/Touch IDも併用できます）。"
            case .voiceMismatch:
                return "登録された声と十分に一致しませんでした。"
            case .invalidName:
                return "呼び名は1〜40文字で入力してください。"
            case .consentRequired:
                return "登録する本人の明示的な同意を確認してください。"
            case .profileLimitReached:
                return "登録できる友人・家族の声は最大20人です。"
            case .duplicateName:
                return "同じ呼び名が登録されています。別の呼び名を使用してください。"
            }
        }
    }

    struct EnrollmentPrompt: Identifiable {
        let id: Int
        let text: String
    }

    @Published private(set) var isEnrolled = false
    @Published private(set) var isVerifying = false
    @Published private(set) var isEnrolling = false
    @Published private(set) var enrollmentStep = 0
    @Published private(set) var knownPeople: [KnownPersonSummary] = []
    @Published private(set) var isIdentifyingSpeaker = false

    var canIdentifySpeakers: Bool {
        isEnrolled || !knownPeople.isEmpty
    }

    let knownPersonEnrollmentPrompts: [EnrollmentPrompt] = [
        EnrollmentPrompt(id: 1, text: "こんにちは、ストラ。"),
        EnrollmentPrompt(id: 2, text: "声の登録と照合に同意します。"),
        EnrollmentPrompt(id: 3, text: "今日もよろしくお願いします。")
    ]

    let enrollmentPrompts: [EnrollmentPrompt] = [
        EnrollmentPrompt(id: 1, text: "こんにちは、STLA。"),
        EnrollmentPrompt(id: 2, text: "今日もよろしくお願いします。"),
        EnrollmentPrompt(id: 3, text: "僕の声を覚えてください。")
    ]

    private let keychainService = "com.stla.ai.voice-identity"
    private let keychainAccount = "administrator-voice-profile"
    private let knownPeopleKeychainAccount = "known-person-voice-profiles"
    private let captureDuration: TimeInterval = 3.0
    private let minimumSpeakerSimilarity: Float = 0.88
    private let minimumSpeakerMargin: Float = 0.035
    private let maximumKnownPeople = 20

    init() {
        isEnrolled = loadProfile() != nil
        knownPeople = loadKnownPersonProfiles().map(\.summary)
    }

    func enroll() async throws {
        guard !isEnrolled else { return }

        try await requestMicrophonePermissionIfNeeded()

        isEnrolling = true
        enrollmentStep = 0
        defer {
            isEnrolling = false
            enrollmentStep = 0
        }

        var profiles: [[Float]] = []
        profiles.reserveCapacity(enrollmentPrompts.count)

        for prompt in enrollmentPrompts {
            enrollmentStep = prompt.id
            // Give the user a short moment to read the prompt before recording.
            try await Task.sleep(nanoseconds: 700_000_000)
            let profile = try await captureVoiceProfile()
            guard !profile.isEmpty else {
                throw VoiceIdentityError.recordingFailed
            }
            profiles.append(profile)
            try await Task.sleep(nanoseconds: 300_000_000)
        }

        let combined = averageProfiles(profiles)
        guard !combined.isEmpty else {
            throw VoiceIdentityError.recordingFailed
        }

        try saveProfile(combined)
        isEnrolled = true
    }

    func verify() async throws -> Bool {
        guard loadProfile() != nil else {
            throw VoiceIdentityError.profileNotEnrolled
        }

        let recognition = try await identifyCurrentSpeaker()
        guard recognition == .administrator else {
            throw VoiceIdentityError.voiceMismatch
        }
        return true
    }

    /// Registers a friend or family member only after the administrator confirms
    /// that the person has explicitly consented to local voice-feature storage.
    /// Raw audio is processed in memory and is never written to disk.
    func enrollKnownPerson(
        name: String,
        relationship: KnownPersonRelationship,
        consentConfirmed: Bool
    ) async throws {
        guard consentConfirmed else { throw VoiceIdentityError.consentRequired }

        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty, normalizedName.count <= 40 else {
            throw VoiceIdentityError.invalidName
        }

        var storedProfiles = loadKnownPersonProfiles()
        guard storedProfiles.count < maximumKnownPeople else {
            throw VoiceIdentityError.profileLimitReached
        }
        guard !storedProfiles.contains(where: {
            $0.displayName.localizedCaseInsensitiveCompare(normalizedName) == .orderedSame
        }) else {
            throw VoiceIdentityError.duplicateName
        }

        try await requestMicrophonePermissionIfNeeded()

        isEnrolling = true
        enrollmentStep = 0
        defer {
            isEnrolling = false
            enrollmentStep = 0
        }

        var samples: [[Float]] = []
        samples.reserveCapacity(knownPersonEnrollmentPrompts.count)

        for prompt in knownPersonEnrollmentPrompts {
            enrollmentStep = prompt.id
            try await Task.sleep(nanoseconds: 700_000_000)
            let vector = try await captureVoiceProfile()
            guard !vector.isEmpty else { throw VoiceIdentityError.recordingFailed }
            samples.append(vector)
            try await Task.sleep(nanoseconds: 300_000_000)
        }

        let combined = averageProfiles(samples)
        guard !combined.isEmpty else { throw VoiceIdentityError.recordingFailed }

        let profile = StoredKnownPersonVoiceProfile(
            id: UUID(),
            displayName: normalizedName,
            relationship: relationship,
            createdAt: .now,
            consentedAt: .now,
            featureVector: combined
        )
        storedProfiles.append(profile)
        try saveKnownPersonProfiles(storedProfiles)
        knownPeople = storedProfiles.map(\.summary)
    }

    func removeKnownPerson(id: UUID) throws {
        let remaining = loadKnownPersonProfiles().filter { $0.id != id }
        try saveKnownPersonProfiles(remaining)
        knownPeople = remaining.map(\.summary)
    }

    /// Performs a single, user-initiated short voice sample. This is not
    /// background listening or continuous speaker diarization.
    func identifyCurrentSpeaker() async throws -> SpeakerRecognition {
        let knownProfiles = loadKnownPersonProfiles()
        guard isEnrolled || !knownProfiles.isEmpty else {
            throw VoiceIdentityError.profileNotEnrolled
        }

        try await requestMicrophonePermissionIfNeeded()
        isIdentifyingSpeaker = true
        defer { isIdentifyingSpeaker = false }

        let current = try await captureVoiceProfile()
        return matchFeatureVector(current)
    }

    /// Classifies one short audio window already captured by the foreground
    /// speech-input session. It never starts another microphone session.
    func identifySpeaker(in samples: [Float], sampleRate: Double) -> SpeakerRecognition {
        guard sampleRate > 0,
              samples.count >= Int(sampleRate * 1.2),
              isEnrolled || !loadKnownPersonProfiles().isEmpty else {
            return .unknown
        }

        let meanSquare = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)
        let rms = sqrt(meanSquare)
        guard rms >= 0.006 else {
            return .unknown
        }

        let vector = makeFeatureVector(from: samples, sampleRate: sampleRate)
        guard !vector.isEmpty else { return .unknown }
        return matchFeatureVector(vector)
    }

    private func matchFeatureVector(_ current: [Float]) -> SpeakerRecognition {
        var candidates: [(score: Float, recognition: SpeakerRecognition)] = []

        if let administratorProfile = loadProfile() {
            candidates.append((
                cosineSimilarity(administratorProfile, current),
                .administrator
            ))
        }

        for profile in loadKnownPersonProfiles() {
            candidates.append((
                cosineSimilarity(profile.featureVector, current),
                .knownPerson(profile.summary)
            ))
        }

        let ranked = candidates.sorted { $0.score > $1.score }
        guard let best = ranked.first, best.score >= minimumSpeakerSimilarity else {
            return .unknown
        }

        // Similar scores are deliberately treated as uncertain. Uncertain
        // matches must never be used to reveal administrator-only information.
        if ranked.count > 1,
           best.score - ranked[1].score < minimumSpeakerMargin {
            return .ambiguous
        }

        return best.recognition
    }

    /// Removes all locally stored voice profiles. Keychain failures are surfaced
    /// instead of reporting a deletion that may not have completed.
    func removeAllVoiceProfiles() throws {
        let knownPeopleQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: knownPeopleKeychainAccount
        ]
        let knownPeopleStatus = SecItemDelete(knownPeopleQuery as CFDictionary)
        guard knownPeopleStatus == errSecSuccess || knownPeopleStatus == errSecItemNotFound else {
            throw VoiceIdentityError.keychainFailed
        }

        let administratorQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        let administratorStatus = SecItemDelete(administratorQuery as CFDictionary)
        guard administratorStatus == errSecSuccess || administratorStatus == errSecItemNotFound else {
            throw VoiceIdentityError.keychainFailed
        }

        isEnrolled = false
        knownPeople = []
    }

    private func saveKnownPersonProfiles(
        _ profiles: [StoredKnownPersonVoiceProfile]
    ) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: knownPeopleKeychainAccount
        ]

        guard !profiles.isEmpty else {
            let deleteStatus = SecItemDelete(query as CFDictionary)
            guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else {
                throw VoiceIdentityError.keychainFailed
            }
            return
        }

        // A passcode-backed, device-only item prevents biometric features from
        // being migrated to another device or read while the device is locked.
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            throw VoiceIdentityError.devicePasscodeRequired
        }

        let data = try JSONEncoder().encode(profiles)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)

        if updateStatus == errSecItemNotFound {
            var saveQuery = query
            saveQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
            saveQuery[kSecValueData as String] = data
            let addStatus = SecItemAdd(saveQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                if addStatus == errSecPasscodeNotSet {
                    throw VoiceIdentityError.devicePasscodeRequired
                }
                throw VoiceIdentityError.keychainFailed
            }
        } else if updateStatus != errSecSuccess {
            throw VoiceIdentityError.keychainFailed
        }
    }

    private func loadKnownPersonProfiles() -> [StoredKnownPersonVoiceProfile] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: knownPeopleKeychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return []
        }

        return (try? JSONDecoder().decode([StoredKnownPersonVoiceProfile].self, from: data)) ?? []
    }

    private func requestMicrophonePermissionIfNeeded() async throws {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return
        case .denied:
            throw VoiceIdentityError.microphoneUnavailable
        case .undetermined:
            break
        @unknown default:
            throw VoiceIdentityError.microphoneUnavailable
        }

        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else {
            throw VoiceIdentityError.microphoneUnavailable
        }
    }

    private func captureVoiceProfile() async throws -> [Float] {
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        defer {
            try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
        }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            throw VoiceIdentityError.microphoneUnavailable
        }

        var samples: [Float] = []
        let lock = NSLock()

        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            lock.withLock {
                samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: count))
            }
        }

        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw VoiceIdentityError.recordingFailed
        }

        do {
            try await Task.sleep(nanoseconds: UInt64(captureDuration * 1_000_000_000))
        } catch {
            engine.stop()
            input.removeTap(onBus: 0)
            throw VoiceIdentityError.recordingFailed
        }

        engine.stop()
        input.removeTap(onBus: 0)

        let captured = lock.withLock { samples }

        guard captured.count > 16_000 else {
            throw VoiceIdentityError.recordingFailed
        }

        return makeFeatureVector(from: captured, sampleRate: format.sampleRate)
    }

    private func averageProfiles(_ profiles: [[Float]]) -> [Float] {
        guard let first = profiles.first, !first.isEmpty else { return [] }
        let count = profiles.count
        guard profiles.allSatisfy({ $0.count == first.count }) else { return [] }

        var result = Array(repeating: Float(0), count: first.count)
        for profile in profiles {
            for index in profile.indices {
                result[index] += profile[index]
            }
        }
        return result.map { $0 / Float(count) }
    }

    private func makeFeatureVector(from samples: [Float], sampleRate: Double) -> [Float] {
        let frameSize = 2048
        let hop = 1024
        var frameFeatures: [[Float]] = []
        var index = 0

        while index + frameSize <= samples.count {
            let frame = Array(samples[index..<(index + frameSize)])
            let rms = sqrt(frame.reduce(0) { $0 + $1 * $1 } / Float(frameSize))
            let mean = frame.reduce(0, +) / Float(frameSize)

            var zeroCrossings: Float = 0
            for i in 1..<frame.count {
                if (frame[i - 1] - mean) * (frame[i] - mean) < 0 {
                    zeroCrossings += 1
                }
            }
            let zcr = zeroCrossings / Float(frameSize)

            let centroid = spectralCentroid(frame: frame, sampleRate: sampleRate)
            let rolloff = spectralRolloff(frame: frame, sampleRate: sampleRate)
            // Pitch estimation is downsampled to reduce foreground CPU cost.
            let pitchFrame = stride(from: 0, to: frame.count, by: 4).map { frame[$0] }
            let pitch = estimatedPitch(frame: pitchFrame, sampleRate: sampleRate / 4)

            frameFeatures.append([
                rms,
                zcr,
                centroid / Float(sampleRate),
                rolloff / Float(sampleRate),
                pitch / Float(sampleRate)
            ])

            index += hop
        }

        guard !frameFeatures.isEmpty else { return [] }

        let width = frameFeatures[0].count
        var means = Array(repeating: Float(0), count: width)
        var deviations = Array(repeating: Float(0), count: width)

        for frame in frameFeatures {
            for i in 0..<width {
                means[i] += frame[i]
            }
        }

        let count = Float(frameFeatures.count)
        means = means.map { $0 / count }

        for frame in frameFeatures {
            for i in 0..<width {
                let delta = frame[i] - means[i]
                deviations[i] += delta * delta
            }
        }

        deviations = deviations.map { sqrt($0 / count) }

        let combined = means + deviations
        let norm = sqrt(combined.reduce(0) { $0 + $1 * $1 })
        return norm > 0 ? combined.map { $0 / norm } : combined
    }

    private func spectralCentroid(frame: [Float], sampleRate: Double) -> Float {
        let half = frame.count / 2
        var weighted: Double = 0
        var total: Double = 0

        for k in 1..<half {
            let magnitude = Double(abs(frame[k]))
            weighted += Double(k) * magnitude
            total += magnitude
        }

        guard total > 0 else { return 0 }
        return Float((weighted / total) * sampleRate / Double(frame.count))
    }

    private func spectralRolloff(frame: [Float], sampleRate: Double) -> Float {
        let half = frame.count / 2
        var magnitudes: [Double] = []
        magnitudes.reserveCapacity(half)

        var total = 0.0
        for k in 1..<half {
            let magnitude = Double(abs(frame[k]))
            magnitudes.append(magnitude)
            total += magnitude
        }

        guard total > 0 else { return 0 }

        let threshold = total * 0.85
        var cumulative = 0.0
        for (index, value) in magnitudes.enumerated() {
            cumulative += value
            if cumulative >= threshold {
                let bin = index + 1
                return Float(Double(bin) * sampleRate / Double(frame.count))
            }
        }

        return 0
    }

    private func estimatedPitch(frame: [Float], sampleRate: Double) -> Float {
        let minFrequency = 80.0
        let maxFrequency = 400.0
        let minLag = max(1, Int(sampleRate / maxFrequency))
        let maxLag = min(frame.count - 2, Int(sampleRate / minFrequency))

        guard minLag < maxLag else { return 0 }

        var bestLag = 0
        var bestCorrelation: Float = 0

        for lag in minLag...maxLag {
            var numerator: Float = 0
            var leftEnergy: Float = 0
            var rightEnergy: Float = 0

            for i in 0..<(frame.count - lag) {
                let left = frame[i]
                let right = frame[i + lag]
                numerator += left * right
                leftEnergy += left * left
                rightEnergy += right * right
            }

            let denominator = sqrt(leftEnergy * rightEnergy)
            guard denominator > 0 else { continue }

            let correlation = numerator / denominator
            if correlation > bestCorrelation {
                bestCorrelation = correlation
                bestLag = lag
            }
        }

        guard bestLag > 0, bestCorrelation >= 0.35 else { return 0 }
        return Float(sampleRate / Double(bestLag))
    }

    private func cosineSimilarity(_ lhs: [Float], _ rhs: [Float]) -> Float {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return 0 }
        let dot = zip(lhs, rhs).reduce(0) { $0 + $1.0 * $1.1 }
        let lhsNorm = sqrt(lhs.reduce(0) { $0 + $1 * $1 })
        let rhsNorm = sqrt(rhs.reduce(0) { $0 + $1 * $1 })
        guard lhsNorm > 0, rhsNorm > 0 else { return 0 }
        return dot / (lhsNorm * rhsNorm)
    }

    private func saveProfile(_ profile: [Float]) throws {
        let data = try JSONEncoder().encode(profile)
        let identityQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]

        let deleteStatus = SecItemDelete(identityQuery as CFDictionary)
        guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else {
            throw VoiceIdentityError.keychainFailed
        }

        var saveQuery = identityQuery
        saveQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        saveQuery[kSecValueData as String] = data
        let status = SecItemAdd(saveQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            if status == errSecPasscodeNotSet {
                throw VoiceIdentityError.devicePasscodeRequired
            }
            throw VoiceIdentityError.keychainFailed
        }
    }

    private func loadProfile() -> [Float]? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }

        return try? JSONDecoder().decode([Float].self, from: data)
    }
}
