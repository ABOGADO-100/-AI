import Foundation
import FoundationModels

@MainActor
enum AIEngineFactory {
    static func makeDefaultEngine() -> LocalAIEngine {
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability {
                return AppleFoundationLocalAIEngine()
            }
        }
        return DemoLocalAIEngine()
    }
}
