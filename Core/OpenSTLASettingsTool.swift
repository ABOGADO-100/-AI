import Foundation
import FoundationModels
import UIKit

@available(iOS 26.0, *)
struct OpenSTLASettingsTool: Tool {
    let name = "open_stla_settings"
    let description = "Opens the STLA app settings page when the person explicitly asks to open STLA settings."

    @Generable
    struct Arguments {
        @Guide(description: "Why the person wants to open STLA settings.")
        let reason: String
    }

    func call(arguments: Arguments) async throws -> String {
        await MainActor.run {
            guard let url = URL(string: UIApplication.openSettingsURLString) else {
                return "STLA設定のURLを作成できませんでした。"
            }

            UIApplication.shared.open(url)
            return "STLAの設定画面を開きました。理由: \(arguments.reason)"
        }
    }
}
