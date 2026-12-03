import Foundation

enum STLAActionError: LocalizedError {
    case administratorRequired
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .administratorRequired:
            return "この操作には管理者認証が必要です。"
        case .unavailable(let reason):
            return reason
        }
    }
}

struct STLAActionContext {
    let isAdministratorAuthenticated: Bool
}

protocol STLAAction {
    var identifier: String { get }
    var displayName: String { get }
    var requiresAdministrator: Bool { get }

    func execute(context: STLAActionContext) async throws -> String
}

struct OpenSettingsAction: STLAAction {
    let identifier = "open-settings"
    let displayName = "STLA設定を開く"
    let requiresAdministrator = false

    func execute(context: STLAActionContext) async throws -> String {
        return "STLAの設定画面はアプリ内から開けます。"
    }
}

struct ProtectedExampleAction: STLAAction {
    let identifier = "protected-example"
    let displayName = "管理者専用操作"
    let requiresAdministrator = true

    func execute(context: STLAActionContext) async throws -> String {
        guard context.isAdministratorAuthenticated else {
            throw STLAActionError.administratorRequired
        }

        return "管理者認証済みです。実際の端末操作はiOSが許可する範囲で実装します。"
    }
}
