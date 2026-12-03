import AVFoundation
import Combine
import Foundation
import Security

@MainActor
final class VoiceIdentityManager: ObservableObject {
    enum VoiceIdentityError: LocalizedError {
        case microphoneUnavailable
        case recordingFailed
        case profileNotEnrolled
        case keychainFailed
        case voiceMismatch

        var errorDescription: String? {
            switch self {
            case .microphoneUnavailable:
                return "マイクを利用できません。iPhoneの設定でSTLAのマイク許可を確認してください。"
            case .recordingFailed:
                return "声の特徴を取得できませんでした。静かな場所でもう一度試してください。"
            case .profileNotEnrolled:
                return "管理者の声がまだ登録されていません。"
            case .keychainFailed:
                return "管理者の声の安全な保存領域へアクセスできませんでした。"
            case .voiceMismatch:
                return "管理者の声として確認できませんでした。"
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

    let enrollmentPrompts: [EnrollmentPrompt] = [
        EnrollmentPrompt(id: 1, text: "こんにちは、STLA。"),
        EnrollmentPrompt(id: 2, text: "今日もよろしくお願いします。"),
        EnrollmentPrompt(id: 3, text: "僕の声を覚えてください。")
    ]

    private let keychainService = "com.stla.ai.voice-identity"
    private let keychainAccount = "administrator-voice-profile"
    private let captureDuration: TimeInterval = 3.0

    init() {
        isEnrolled = loadProfile() != nil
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
        guard let stored = loadProfile() else {
            throw VoiceIdentityError.profileNotEnrolled
        }

        try await requestMicrophonePermissionIfNeeded()

        isVerifying = true
        defer { isVerifying = false }

        let current = try await captureVoiceProfile()
        let similarity = cosineSimilarity(stored, current)

        guard similarity >= 0.88 else {
            throw VoiceIdentityError.voiceMismatch
        }

        return true
    }

    func removeEnrollment() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(query as CFDictionary)
        isEnrolled = false
    }

    private func requestMicrophonePermissionIfNeeded() async throws {
        let permission = AVAudioSession.sharedInstance().recordPermission
        if permission == .granted {
            return
        }
        if permission == .denied {
            throw VoiceIdentityError.microphoneUnavailable
        }

        let granted = await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { allowed in
                continuation.resume(returning: allowed)
            }
        }

        guard granted else {
            throw VoiceIdentityError.microphoneUnavailable
        }
    }

    private func captureVoiceProfile() async throws -> [Float] {
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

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
            lock.lock()
            samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: count))
            lock.unlock()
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
            try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
            throw VoiceIdentityError.recordingFailed
        }

        engine.stop()
        input.removeTap(onBus: 0)
        try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)

        lock.lock()
        let captured = samples
        lock.unlock()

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
            let pitch = estimatedPitch(frame: frame, sampleRate: sampleRate)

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
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
            kSecValueData as String: data
        ]

        SecItemDelete(query as CFDictionary)
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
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
