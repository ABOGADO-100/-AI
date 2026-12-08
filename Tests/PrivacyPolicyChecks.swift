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

        // Isolated memory-store tests: no real user memory files are touched.
        let testDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("STLA-Memory-Tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: testDirectory) }

        var testNow = Date(timeIntervalSince1970: 1_800_000_000)
        let store = MemoryStore(storageDirectory: testDirectory, now: { testNow })
        store.add("岩手県の地域活性化に関心がある", kind: .preference)
        store.addMediumTerm("今週の課題を進める", kind: .general)
        precondition(store.memories.count == 1, "Long-term memory was not stored")
        precondition(store.mediumTermMemories.count == 1, "Medium-term memory was not stored")

        let longTermID = store.memories[0].id
        let originalCreatedAt = store.memories[0].createdAt
        let mediumTermID = store.mediumTermMemories[0].id
        store.markUsed(texts: ["岩手県の地域活性化に関心がある", "今週の課題を進める"])
        precondition(store.memories[0].useCount == 1, "Long-term use count was not updated")
        precondition(store.mediumTermMemories[0].useCount == 1, "Medium-term use count was not updated")

        let updatedMemory = "岩手県のITを活用した地域活性化に関心がある"
        precondition(
            store.update(id: longTermID, to: updatedMemory, kind: .preference),
            "Long-term memory update failed"
        )
        precondition(store.memories[0].id == longTermID, "Memory identity changed during update")
        precondition(store.memories[0].createdAt == originalCreatedAt, "Creation date changed during update")
        precondition(!store.update(id: longTermID, to: "password: do-not-store"), "Unsafe memory update was accepted")

        // A short phrase must not delete a longer, unrelated memory.
        store.forget("岩手県")
        precondition(store.memories.count == 1, "Partial phrase deletion removed an unrelated memory")
        store.forget(updatedMemory)
        precondition(store.memories.isEmpty, "Exact memory deletion failed")
        precondition(store.mediumTermMemories.count == 1, "Deleting long-term memory removed medium-term data")

        store.add("再起動後も残る長期記憶")
        let persisted = MemoryStore(storageDirectory: testDirectory, now: { testNow })
        precondition(
            persisted.memories.contains(where: { $0.text == "再起動後も残る長期記憶" }),
            "Long-term memory did not survive reload"
        )
        precondition(persisted.mediumTermMemories.count == 1, "Medium-term memory did not survive reload")
        precondition(persisted.mediumTermMemories[0].useCount == 1, "Medium-term usage metadata did not persist")
        precondition(
            persisted.update(id: mediumTermID, to: "今週の課題を完了する", kind: .general),
            "Medium-term memory update failed"
        )
        precondition(persisted.mediumTermMemories[0].id == mediumTermID, "Medium-term identity changed during update")
        precondition(
            !persisted.update(id: mediumTermID, to: "API key: unsafe-value"),
            "Unsafe medium-term memory update was accepted"
        )

        // Medium-term data expires after 14 days, using last-used time.
        testNow = testNow.addingTimeInterval(15 * 24 * 60 * 60)
        _ = persisted.mediumTermContext()
        precondition(persisted.mediumTermMemories.isEmpty, "Expired medium-term memory was retained")

        persisted.add("長期削除テスト")
        persisted.addMediumTerm("中期削除テスト")
        persisted.clear()
        precondition(persisted.memories.isEmpty, "Long-term clear failed")
        precondition(persisted.mediumTermMemories.count == 1, "Long-term clear affected medium-term memory")
        persisted.clearAll()
        precondition(persisted.memories.isEmpty && persisted.mediumTermMemories.isEmpty, "Clear-all did not clear both stores")

        print("Privacy, search, and memory regression checks passed: \(cases.count + 23) assertions")
    }
}
