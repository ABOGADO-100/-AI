import Foundation
import LocalAuthentication

@MainActor
final class AdministratorAuthenticator: ObservableObject {
    @Published private(set) var isAuthenticated = false
    @Published var errorMessage: String?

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
            isAuthenticated = success
            errorMessage = nil
            return success
        } catch {
            isAuthenticated = false
            errorMessage = error.localizedDescription
            return false
        }
    }

    func lock() {
        isAuthenticated = false
        errorMessage = nil
    }
}
