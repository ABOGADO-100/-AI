import Foundation

enum KnownPersonRelationship {
    case friend
    case family

    var displayName: String {
        switch self {
        case .friend: return "友人"
        case .family: return "家族"
        }
    }
}

struct KnownPersonSummary {
    let displayName: String
    let relationship: KnownPersonRelationship
}

@main
struct PrivacyPolicyChecks {
    @MainActor
    static func main() {
        let cases: [(name: String, value: String, expected: Bool)] = [
            ("normal Japanese text", "岩手県でITを使った地域活性化を考えています。", true),
            ("email address", "連絡先はexample.person@example.comです。", false),
            ("email address before ASCII punctuation", "メールはsupport@example.com.です", false),
            ("Japanese phone number", "電話番号は090-1234-5678です。", false),
            ("payment card number", "4111 1111 1111 1111", false),
            ("bearer token", "Bearer abcdefghijklmnopqrstuvwxyz1234", false),
            ("password marker", "password: sample-value", false),
            ("empty value", "   \n", false),
            ("overlong value", String(repeating: "あ", count: 301), false)
        ]

        for test in cases {
            let actual = STLASecurityPolicy.canStoreLongTermMemory(test.value)
            precondition(
                actual == test.expected,
                "Privacy policy check failed: \(test.name), expected \(test.expected), got \(actual)"
            )
        }

        let response = """
        一般向けの案内です。
        管理者情報はここに表示しません。
        続きの一般情報です。
        """
        let redacted = STLASecurityPolicy.redactThirdPartyResponse(response)
        precondition(!redacted.contains("管理者情報"), "Third-party response redaction failed")
        precondition(redacted.contains("一般向けの案内です。"), "Safe response text was removed")

        let trustedResult = OnlineSearchResult(
            id: "trusted",
            title: "公式資料",
            snippet: "根拠となる説明です。",
            url: URL(string: "https://example.com/official")
        )
        let unsafeURLResult = OnlineSearchResult(
            id: "unsafe",
            title: "不正なリンクを含む結果",
            snippet: "追加の説明です。",
            url: URL(string: "javascript:alert(1)")
        )
        let summarized = OnlineSearchFormatter.format(
            query: "STLA",
            results: [trustedResult, unsafeURLResult],
            summary: "要点の要約です。[1]"
        )
        precondition(summarized.contains("要点の要約です。[1]"), "Search summary was not included")
        precondition(summarized.contains("https://example.com/official"), "HTTPS source URL was omitted")
        precondition(!summarized.contains("javascript:"), "Unsafe source URL was displayed")

        let unsummarized = OnlineSearchFormatter.format(
            query: "STLA",
            results: [trustedResult],
            summary: nil
        )
        precondition(unsummarized.contains("根拠となる説明です。"), "Raw result fallback was not preserved")

        print("Privacy and online-search regression checks passed: \(cases.count + 6) assertions")
    }
}
