import Combine
import Foundation
import LocalAuthentication

@MainActor
final class AdministratorAuthenticator: ObservableObject {
    @Published private(set) var isAuthenticated = false
    @Published private(set) var authenticatedAt: Date?
    @Published var errorMessage: String?

    let voiceIdentityManager = VoiceIdentityManager()

    // Administrator authentication is intentionally persistent for the current
    // app/device trust state. There is no automatic 15-minute timeout.
    // The administrator can still lock the session explicitly.
    func authenticate() async -> Bool {
        guard voiceIdentityManager.isEnrolled else {
            errorMessage = "管理者の声がまだ登録されていません。先に管理者の声を登録してください。"
            return false
        }

        let deviceOwnerVerified = await verifyDeviceOwner(
            reason: "STLAの管理者専用情報を開くため、iPhoneの本人確認を行います。"
        )
        guard deviceOwnerVerified else {
            clearAdministratorSession()
            return false
        }

        do {
            let matched = try await voiceIdentityManager.verify()
            guard STLASecurityPolicy.canGrantAdministratorAccess(
                deviceOwnerVerified: deviceOwnerVerified,
                administratorVoiceMatched: matched
            ) else {
                clearAdministratorSession()
                errorMessage = "管理者の声として確認できませんでした。"
                return false
            }

            establishAdministratorSession()
            return true
        } catch {
            clearAdministratorSession()
            errorMessage = error.localizedDescription
            return false
        }
    }

    // First-time voice enrollment is a local setup action. After enrollment,
    // every administrator verification combines device-owner authentication and voice matching.
    func enrollAdministratorVoice() async -> Bool {
        guard !voiceIdentityManager.isEnrolled else {
            errorMessage = "管理者の声はすでに登録されています。"
            return false
        }

        guard await verifyDeviceOwner(
            reason: "STLAの管理者を登録するため、iPhoneの本人確認を行います。"
        ) else {
            clearAdministratorSession()
            return false
        }

        do {
            try await voiceIdentityManager.enroll()
            establishAdministratorSession()
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func authenticateByVoice() async -> Bool {
        return await authenticate()
    }

    func enrollKnownPersonVoice(
        name: String,
        relationship: KnownPersonRelationship,
        consentConfirmed: Bool
    ) async -> Bool {
        guard isAuthenticated else {
            errorMessage = "友人・家族の声を登録するには管理者認証が必要です。"
            return false
        }

        do {
            try await voiceIdentityManager.enrollKnownPerson(
                name: name,
                relationship: relationship,
                consentConfirmed: consentConfirmed
            )
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func removeKnownPersonVoice(id: UUID) {
        guard isAuthenticated else {
            errorMessage = "登録情報を変更するには管理者認証が必要です。"
            return
        }

        do {
            try voiceIdentityManager.removeKnownPerson(id: id)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func identifyCurrentSpeaker() async -> SpeakerRecognition {
        do {
            let result = try await voiceIdentityManager.identifyCurrentSpeaker()
            switch result {
            case .administrator:
                // Speaker classification alone never grants administrator access.
                // The dedicated administrator authentication action is required.
                if !isAuthenticated {
                    clearAdministratorSession()
                }
            case .knownPerson(_), .unknown, .ambiguous:
                // A different or uncertain speaker must not inherit an existing
                // administrator session.
                clearAdministratorSession()
            }
            return result
        } catch {
            clearAdministratorSession()
            errorMessage = error.localizedDescription
            return .unknown
        }
    }

    func applySpeakerRecognition(_ result: SpeakerRecognition) {
        switch result {
        case .administrator:
            // Matching the administrator's voice in a normal conversation does
            // not create or extend an administrator authentication session.
            if !isAuthenticated {
                clearAdministratorSession()
            }
        case .knownPerson(_), .unknown, .ambiguous:
            clearAdministratorSession()
        }
    }

    func removeVoiceEnrollment() {
        guard isAuthenticated else {
            errorMessage = "先に管理者認証を行ってください。"
            return
        }

        do {
            try voiceIdentityManager.removeAllVoiceProfiles()
            clearAdministratorSession()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func lock() {
        clearAdministratorSession()
        errorMessage = nil
    }

    private func verifyDeviceOwner(reason: String) async -> Bool {
        let context = LAContext()
        context.localizedFallbackTitle = "パスコードを使用"

        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            errorMessage = "管理者認証にはiPhoneの画面ロック（パスコードまたはFace ID/Touch ID）が必要です。設定してから再度お試しください。"
            return false
        }

        do {
            let authenticated = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: reason
            )
            guard authenticated else {
                errorMessage = "iPhone本体の本人確認が完了しませんでした。"
                return false
            }
            errorMessage = nil
            return true
        } catch {
            errorMessage = "iPhone本体の本人確認がキャンセルされたか、完了しませんでした。"
            return false
        }
    }

    private func establishAdministratorSession() {
        isAuthenticated = true
        authenticatedAt = .now
        errorMessage = nil
    }

    private func clearAdministratorSession() {
        isAuthenticated = false
        authenticatedAt = nil
    }
}
