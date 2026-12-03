import Combine
import Foundation
import LocalAuthentication

@MainActor
final class AdministratorAuthenticator: ObservableObject {
    @Published private(set) var isAuthenticated = false
    @Published private(set) var authenticatedAt: Date?
    @Published private(set) var sessionExpiresAt: Date?
    @Published var errorMessage: String?

    let voiceIdentityManager = VoiceIdentityManager()

    // Administrator access is intentionally short-lived. This prevents an
    // unlocked session from becoming a permanent trust decision.
    private let sessionLifetime: TimeInterval = 15 * 60
    private var expirationTask: Task<Void, Never>?

    func authenticate() async -> Bool {
        let context = LAContext()
        var error: NSError?

        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            errorMessage = "この端末では管理者認証を利用できません。"
            isAuthenticated = false
            return false
        }

        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "STLAの管理者機能を利用するために認証します。"
            )
            if success {
                establishAdministratorSession()
            } else {
                clearAdministratorSession()
            }
            return success
        } catch {
            isAuthenticated = false
            errorMessage = error.localizedDescription
            return false
        }
    }

    func enrollAdministratorVoice() async -> Bool {
        guard isAuthenticated else {
            errorMessage = "先に管理者認証を行ってください。"
            return false
        }

        do {
            try await voiceIdentityManager.enroll()
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func authenticateByVoice() async -> Bool {
        guard voiceIdentityManager.isEnrolled else {
            errorMessage = "管理者の声が登録されていません。"
            return false
        }

        do {
            let matched = try await voiceIdentityManager.verify()
            guard matched else {
                isAuthenticated = false
                errorMessage = "管理者の声として確認できませんでした。"
                return false
            }

            // Voice is an additional local signal. Require device-owner
            // authentication before granting the administrator session.
            return await authenticate()
        } catch {
            isAuthenticated = false
            errorMessage = error.localizedDescription
            return false
        }
    }

    func removeVoiceEnrollment() {
        guard isAuthenticated else {
            errorMessage = "先に管理者認証を行ってください。"
            return
        }
        voiceIdentityManager.removeEnrollment()
        errorMessage = nil
    }

    func lock() {
        clearAdministratorSession()
        errorMessage = nil
    }

    func refreshSessionIfNeeded() {
        guard isAuthenticated else { return }
        guard let expiresAt = sessionExpiresAt, expiresAt > .now else {
            clearAdministratorSession()
            errorMessage = "管理者セッションの有効期限が切れました。"
            return
        }
    }

    private func establishAdministratorSession() {
        expirationTask?.cancel()
        isAuthenticated = true
        authenticatedAt = .now
        sessionExpiresAt = .now.addingTimeInterval(sessionLifetime)

        expirationTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(
                    nanoseconds: UInt64(self.sessionLifetime * 1_000_000_000)
                )
            } catch {
                return
            }

            guard !Task.isCancelled else { return }
            self.clearAdministratorSession()
            self.errorMessage = "管理者セッションの有効期限が切れました。"
        }
    }

    private func clearAdministratorSession() {
        expirationTask?.cancel()
        expirationTask = nil
        isAuthenticated = false
        authenticatedAt = nil
        sessionExpiresAt = nil
    }

    deinit {
        expirationTask?.cancel()
    }
}
