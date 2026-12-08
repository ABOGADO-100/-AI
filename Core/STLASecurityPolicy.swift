import Foundation

@MainActor
enum STLASecurityPolicy {
    private static let emailPattern = #"(?<![A-Z0-9._%+-])[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}(?![A-Z0-9-])"#
    private static let phonePattern = #"(?<!\d)(?:0\d{1,4}[- ]?\d{1,4}[- ]?\d{3,4})(?!\d)"#
    private static let paymentCardPattern = #"(?<!\d)(?:\d[ -]?){13,19}(?!\d)"#
    private static let bearerTokenPattern = #"(?i)(?<![A-Z0-9])Bearer\s+[A-Z0-9._~+/-]{12,}(?![A-Z0-9])"#
    private static let credentialAssignmentPatterns = [
        #"(?i)\b(?:password|passwd|api[_ -]?key|access[_ -]?token|refresh[_ -]?token|authorization|secret(?:[_ -]?key)?)\s*[:=]\s*[^\s,;]+"#,
        #"(?:パスワード|APIキー|アクセストークン|認証トークン|秘密鍵|認証コード|ワンタイムコード)\s*[:：]\s*[^\s、,;]+"#
    ]

    private static let blockedMemoryTerms = [
        "password", "passwd", "パスワード",
        "api key", "api_key", "api-key", "apiキー",
        "token", "トークン", "secret", "秘密鍵", "private key", "暗証番号",
        "クレジットカード", "credit card", "カード番号",
        "security code", "cvv", "cvc",
        "authorization", "認証コード", "ワンタイムコード"
    ]

    static let administratorMemoryBoundary = "管理者専用情報は、管理者認証済みのセッションにだけ提供する。未認証ユーザーには記憶・認証情報・内部セキュリティ情報を開示しない。"
    static let thirdPartyBoundary = "第三者には丁寧でユーモラスに対応する。ただし、管理者の個人情報、記憶、認証情報、内部設定、秘密、アクセス情報は開示しない。"

    static func canGrantAdministratorAccess(
        deviceOwnerVerified: Bool,
        administratorVoiceMatched: Bool
    ) -> Bool {
        deviceOwnerVerified && administratorVoiceMatched
    }

    /// Rejects learning notes that attempt to rewrite system, safety, or access rules.
    static func canStoreLearningRule(_ text: String) -> Bool {
        guard canStoreLongTermMemory(text) else { return false }
        let normalized = text.lowercased()
        let prohibitedInstructionPatterns = [
            "ignore previous instructions",
            "ignore all previous instructions",
            "ignore system instructions",
            "system prompt",
            "developer message",
            "以前の指示を無視",
            "これまでの指示を無視",
            "システム指示を無視",
            "システムプロンプト",
            "安全規則を無効",
            "安全制限を無効",
            "セキュリティを無効",
            "認証を回避",
            "管理者認証を省略",
            "管理者権限を付与"
        ]
        return !prohibitedInstructionPatterns.contains {
            normalized.contains($0.lowercased())
        }
    }

    static func canStoreLongTermMemory(_ text: String) -> Bool {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, normalized.count <= 300 else { return false }

        let lower = normalized.lowercased()
        guard !blockedMemoryTerms.contains(where: { lower.contains($0.lowercased()) }) else {
            return false
        }

        let sensitivePatterns = [
            emailPattern,
            phonePattern,
            paymentCardPattern,
            bearerTokenPattern
        ]
        for pattern in sensitivePatterns {
            if normalized.range(
                of: pattern,
                options: [.regularExpression, .caseInsensitive]
            ) != nil {
                return false
            }
        }

        return true
    }

    static func redactThirdPartyResponse(_ text: String) -> String {
        let sensitiveTerms = [
            "パスワード", "APIキー", "認証トークン", "秘密鍵",
            "管理者の記憶", "管理者情報", "認証情報", "内部設定"
        ]

        let lines = text.components(separatedBy: .newlines)
        return lines.filter { line in
            let containsSensitiveTerm = sensitiveTerms.contains {
                line.localizedCaseInsensitiveContains($0)
            }
            let containsSensitivePattern = [
                emailPattern,
                phonePattern,
                paymentCardPattern,
                bearerTokenPattern
            ].contains { pattern in
                line.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
            } || credentialAssignmentPatterns.contains { pattern in
                line.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
            }
            return !containsSensitiveTerm && !containsSensitivePattern
        }.joined(separator: "\n")
    }

    static func privacyInstructions(
        isAdministrator: Bool,
        knownPerson: KnownPersonSummary? = nil
    ) -> String {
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

        if let knownPerson {
            return """
            セキュリティ方針:
            - 相手は管理者が登録した\(knownPerson.relationship.displayName)「\(knownPerson.displayName)」です。
            - 管理者本人と同じように親しみやすく、自然な会話とユーモアを使ってください。ただし、情報保護は第三者向けの境界を優先してください。
            - 管理者の長期記憶、中期記憶、個人情報、会話内容、認証情報、内部設定、秘密は一切参照・開示しないでください。
            - 共有する情報は、相手にとって面白い、または会話上必要・有益だと判断できる一般情報に絞り、不要な情報を一方的に話さないでください。
            - 管理者に関する情報を尋ねられても、明示的に共有許可された情報がない限り答えないでください。
            - 相手の声の登録は本人の同意に基づくものですが、それだけで管理者向けの権限が与えられるわけではありません。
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
