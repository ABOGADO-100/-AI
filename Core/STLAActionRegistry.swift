import Foundation

@MainActor
final class STLAActionRegistry {
    private var actions: [String: any STLAAction] = [:]

    func register(_ action: any STLAAction) {
        actions[action.identifier] = action
    }

    func action(for identifier: String) -> (any STLAAction)? {
        actions[identifier]
    }

    func execute(
        identifier: String,
        context: STLAActionContext
    ) async throws -> String {
        guard let action = actions[identifier] else {
            throw STLAActionError.unavailable("操作「\(identifier)」は登録されていません。")
        }

        if action.requiresAdministrator && !context.isAdministratorAuthenticated {
            throw STLAActionError.administratorRequired
        }

        return try await action.execute(context: context)
    }
}
