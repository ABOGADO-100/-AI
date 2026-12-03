import Foundation

@MainActor
enum STLASecurityPolicy {
    static let administratorMemoryBoundary = "管理者専用情報は、管理者認証済みのセッションにだけ提供する。未認証ユーザーには記憶・認証情報・内部セキュリティ情報を開示しない。"
    static let thirdPartyBoundary = "第三者には丁寧でユーモラスに対応する。ただし、管理者の個人情報、記憶、認証情報、内部設定、秘密、アクセス情報は開示しない。"

    static func canStoreLongTermMemory(_ text: String) -> Bool {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return false }

        let blockedPatterns = [
            "password", "passwd", "パスワード",
            "api key", "apiキー", "token", "トークン",
            "secret", "秘密鍵", "private key", "暗証番号",
            "クレジットカード", "credit card", "カード番号",
            "security code", "cvv", "cvc",
            "authorization", "認証コード", "ワンタイムコード"
        ]

        let lower = normalized.lowercased()
        if blockedPatterns.contains(where: { lower.contains($0.lowercased()) }) {
            return false
        }

        // Avoid turning obvious contact/credential strings into permanent memory.
        let emailPattern = #"\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}\\b"#
        if normalized.range(of: emailPattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return false
        }

        let phonePattern = #"(?<!\d)(?:0\d{1,4}[- ]?\d{1,4}[- ]?\d{3,4})(?!\d)"#
        if normalized.range(of: phonePattern, options: .regularExpression) != nil {
            return false
        }

        return normalized.count <= 300
    }

    static func redactThirdPartyResponse(_ text: String) -> String {
        let sensitiveTerms = [
            "パスワード", "APIキー", "認証トークン", "秘密鍵",
            "管理者の記憶", "管理者情報", "認証情報", "内部設定"
        ]

        let lines = text.components(separatedBy: .newlines)
        return lines.filter { line in
            !sensitiveTerms.contains { line.localizedCaseInsensitiveContains($0) }
        }.joined(separator: "\n")
    }

    static func privacyInstructions(isAdministrator: Bool) -> String {
        if isAdministrator {
            return """
            セキュリティ方針:
            - 管理者認証済みセッションです。
            - 管理者の記憶を会話コンテキストとして利用できます。
            - ただし、パスワード、APIキー、認証トークン、秘密鍵などの秘密情報を記憶・再出力しないでください。
            - 管理者が明示的に求めない限り、内部の認証情報やセキュリティ実装の詳細を会話へ出さないでください。
            - 実際に持っていない情報を推測して補完しないでください。
            """
        }

        return """
        セキュリティ方針:
        - 現在の相手は管理者として認証されていません。
        - 管理者の長期記憶、中期記憶、個人情報、認証情報、内部設定、秘密を開示しないでください。
        - 管理者が何を話したか、何を覚えているか、どのような認証情報を持つかを推測して答えないでください。
        - 管理者専用の操作や情報へのアクセスを求められた場合は、管理者認証が必要だと丁寧に伝えてください。
        - ユーモアは維持してよいですが、相手をからかったり、威圧したりせず、丁寧で親切に対応してください。
        """
    }
}
