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

        print("Privacy policy regression checks passed: \(cases.count + 2) assertions")
    }
}
