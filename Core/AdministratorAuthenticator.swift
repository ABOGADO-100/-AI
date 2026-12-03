import Combine
import Foundation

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

        do {
            let matched = try await voiceIdentityManager.verify()
            guard matched else {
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
    // all administrator verification is performed by voice.
    func enrollAdministratorVoice() async -> Bool {
        guard !voiceIdentityManager.isEnrolled else {
            errorMessage = "管理者の声はすでに登録されています。"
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

    func removeVoiceEnrollment() {
        guard isAuthenticated else {
            errorMessage = "先に管理者認証を行ってください。"
            return
        }

        voiceIdentityManager.removeEnrollment()
        clearAdministratorSession()
        errorMessage = nil
    }

    func lock() {
        clearAdministratorSession()
        errorMessage = nil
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
