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
                return "マイクを利用できません。"
            case .recordingFailed:
                return "声の特徴を取得できませんでした。"
            case .profileNotEnrolled:
                return "管理者の声がまだ登録されていません。"
            case .keychainFailed:
                return "管理者の声の安全な保存領域へアクセスできませんでした。"
            case .voiceMismatch:
                return "管理者の声として確認できませんでした。"
            }
        }
    }

    @Published private(set) var isEnrolled = false
    @Published private(set) var isVerifying = false

    private let keychainService = "com.stla.ai.voice-identity"
    private let keychainAccount = "administrator-voice-profile"
    private let captureDuration: TimeInterval = 2.0

    init() {
        isEnrolled = loadProfile() != nil
    }

    func enroll() async throws {
        let profile = try await captureVoiceProfile()
        try saveProfile(profile)
        isEnrolled = true
    }

    func verify() async throws -> Bool {
        guard let stored = loadProfile() else {
            throw VoiceIdentityError.profileNotEnrolled
        }

        isVerifying = true
        defer { isVerifying = false }

        let current = try await captureVoiceProfile()
        let similarity = cosineSimilarity(stored, current)

        // This is intentionally conservative. Voice identity is an additional
        // signal and is paired with device authentication by AdministratorAuthenticator.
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

    private func captureVoiceProfile() async throws -> [Float] {
        guard AVAudioSession.sharedInstance().recordPermission == .granted else {
            throw VoiceIdentityError.microphoneUnavailable
        }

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

        try await Task.sleep(nanoseconds: UInt64(captureDuration * 1_000_000_000))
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

    private func makeFeatureVector(from samples: [Float], sampleRate: Double) -> [Float] {
        let frameSize = 2048
        let hop = 1024
        var vector: [Float] = []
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

            vector.append(rms)
            vector.append(zcr)
            vector.append(centroid / Float(sampleRate))
            vector.append(rolloff / Float(sampleRate))

            index += hop
        }

        guard !vector.isEmpty else { return [] }

        // Aggregate frame features into a stable signature.
        let width = 4
        var aggregated = Array(repeating: Float(0), count: width)
        var count: Float = 0

        for start in stride(from: 0, to: vector.count, by: width) {
            guard start + width <= vector.count else { break }
            for i in 0..<width {
                aggregated[i] += vector[start + i]
            }
            count += 1
        }

        guard count > 0 else { return [] }
        aggregated = aggregated.map { $0 / count }

        let norm = sqrt(aggregated.reduce(0) { $0 + $1 * $1 })
        return norm > 0 ? aggregated.map { $0 / norm } : aggregated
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
