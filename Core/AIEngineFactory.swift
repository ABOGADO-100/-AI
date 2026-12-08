import Foundation
import FoundationModels

@MainActor
enum AIEngineFactory {
    static func makeDefaultEngine(useOnDeviceDeepLearning: Bool = true) -> LocalAIEngine {
        guard useOnDeviceDeepLearning else {
            return DemoLocalAIEngine()
        }

        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability {
                return AppleFoundationLocalAIEngine()
            }
        }
        return DemoLocalAIEngine()
    }

    static func deepLearningStatus(isEnabled: Bool) -> String {
        guard isEnabled else {
            return "端末内の深層学習モデルはオフです。簡易ローカル応答へ切り替わっています。"
        }

        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability {
                return "Apple Foundation Modelsを利用できます。深層学習モデルの推論は端末内で実行されます。"
            }
            return "この端末ではオンデバイスモデルを利用できないため、簡易ローカル応答へ自動的に切り替わります。"
        }

        return "深層学習モデルにはiOS 26以降が必要です。簡易ローカル応答を利用します。"
    }
}
