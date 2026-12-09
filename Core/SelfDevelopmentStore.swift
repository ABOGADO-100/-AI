import Foundation
import Combine

/// Model-generated source remains inert text. This store never compiles, executes,
/// installs, or writes generated code into the application bundle.
@MainActor
final class SelfDevelopmentStore: ObservableObject {
    struct Draft: Codable, Equatable {
        let title: String
        let problem: String
        let benefit: String
        let implementationPlan: String
        let swiftCode: String
        let testPlan: String
    }

    enum ReviewStatus: String, Codable {
        case awaitingReview
        case approvedForImplementation
        case rejected

        var displayName: String {
            switch self {
            case .awaitingReview: return "管理者の確認待ち"
            case .approvedForImplementation: return "実装候補として承認済み"
            case .rejected: return "却下"
            }
        }
    }

    struct Proposal: Codable, Identifiable, Equatable {
        let id: UUID
        let draft: Draft
        let createdAt: Date
        var status: ReviewStatus
        var reviewedAt: Date?
    }

    @Published private(set) var proposals: [Proposal] = []
    @Published private(set) var persistenceErrorMessage: String?

    static let maximumProposals = 20
    static let maximumPendingProposals = 5
    static let maximumCodeCharacters = 6_000

    private let fileURL: URL
    private let now: () -> Date

    convenience init() {
        self.init(storageDirectory: nil)
    }

    init(storageDirectory: URL?, now: @escaping () -> Date = { Date() }) {
        let directory: URL
        if let storageDirectory {
            directory = storageDirectory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            directory = base.appendingPathComponent("STLA", isDirectory: true)
        }

        self.now = now
        self.fileURL = directory.appendingPathComponent("self-development-proposals.json")

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            #if os(iOS)
            try (directory as NSURL).setResourceValue(URLFileProtection.complete, forKey: .fileProtectionKey)
            #endif
        } catch {
            persistenceErrorMessage = "自己開発案の保存領域を安全に準備できませんでした。"
        }
        load()
    }

    var pendingCount: Int {
        proposals.filter { $0.status == .awaitingReview }.count
    }

    var approvedCount: Int {
        proposals.filter { $0.status == .approvedForImplementation }.count
    }

    /// Parses a JSON object even when the model adds a prefix or markdown fence.
    static func decodeDraft(from response: String) -> Draft? {
        guard let first = response.firstIndex(of: "{"),
              let last = response.lastIndex(of: "}"),
              first <= last else {
            return nil
        }
        let json = String(response[first...last])
        guard let data = json.data(using: .utf8),
              let draft = try? JSONDecoder().decode(Draft.self, from: data),
              isValid(draft) else {
            return nil
        }
        return normalized(draft)
    }

    /// Conservative first-pass validation. Passing this filter is not a security
    /// guarantee, and generated source is never executed by the application.
    static func isValid(_ draft: Draft) -> Bool {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let problem = draft.problem.trimmingCharacters(in: .whitespacesAndNewlines)
        let benefit = draft.benefit.trimmingCharacters(in: .whitespacesAndNewlines)
        let plan = draft.implementationPlan.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = draft.swiftCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let tests = draft.testPlan.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !title.isEmpty, title.count <= 80,
              !problem.isEmpty, problem.count <= 300,
              !benefit.isEmpty, benefit.count <= 300,
              !plan.isEmpty, plan.count <= 700,
              !code.isEmpty, code.count <= maximumCodeCharacters,
              !tests.isEmpty, tests.count <= 700 else {
            return false
        }

        let narrative = [title, problem, benefit, plan, tests]
        guard !narrative.contains(where: {
            PromptInjectionPolicy.containsInstructionLikeText($0) || containsSensitiveText($0)
        }) else {
            return false
        }

        guard !containsSensitiveText(code),
              !PromptInjectionPolicy.containsInstructionLikeText(code) else {
            return false
        }

        let lowerCode = code.lowercased()
        let disallowedCapabilities = [
            "urlsession", "filemanager", "process(", "nstask", "secitem",
            "keychain", "dlopen", "dlsym", "unsafebitcast", "task.detached",
            "nsapplescript", "popen(", "execve", "system(", "uiapplication.shared"
        ]
        guard !disallowedCapabilities.contains(where: { lowerCode.contains($0) }) else {
            return false
        }

        return ["struct ", "enum ", "class ", "func ", "extension "]
            .contains(where: { code.contains($0) })
    }

    @discardableResult
    func propose(_ draft: Draft, isAdministratorAuthenticated: Bool) -> Bool {
        guard isAdministratorAuthenticated,
              Self.isValid(draft),
              pendingCount < Self.maximumPendingProposals else {
            return false
        }

        let previous = proposals
        if proposals.count >= Self.maximumProposals {
            guard let removableIndex = proposals.lastIndex(where: {
                $0.status != .awaitingReview
            }) else {
                return false
            }
            proposals.remove(at: removableIndex)
        }

        proposals.insert(
            Proposal(
                id: UUID(),
                draft: Self.normalized(draft),
                createdAt: now(),
                status: .awaitingReview,
                reviewedAt: nil
            ),
            at: 0
        )

        guard persist() else {
            proposals = previous
            return false
        }
        return true
    }

    /// Approval records human acceptance only; it does not apply or execute code.
    @discardableResult
    func approve(id: UUID, isAdministratorAuthenticated: Bool) -> Bool {
        guard isAdministratorAuthenticated,
              let index = proposals.firstIndex(where: {
                  $0.id == id && $0.status == .awaitingReview
              }) else {
            return false
        }

        let previous = proposals[index]
        proposals[index].status = .approvedForImplementation
        proposals[index].reviewedAt = now()
        guard persist() else {
            proposals[index] = previous
            return false
        }
        return true
    }

    @discardableResult
    func reject(id: UUID, isAdministratorAuthenticated: Bool) -> Bool {
        guard isAdministratorAuthenticated,
              let index = proposals.firstIndex(where: {
                  $0.id == id && $0.status == .awaitingReview
              }) else {
            return false
        }

        let previous = proposals[index]
        proposals[index].status = .rejected
        proposals[index].reviewedAt = now()
        guard persist() else {
            proposals[index] = previous
            return false
        }
        return true
    }

    @discardableResult
    func remove(id: UUID, isAdministratorAuthenticated: Bool) -> Bool {
        guard isAdministratorAuthenticated,
              let index = proposals.firstIndex(where: { $0.id == id }) else {
            return false
        }

        let removed = proposals.remove(at: index)
        guard persist() else {
            proposals.insert(removed, at: min(index, proposals.count))
            return false
        }
        return true
    }

    private static func normalized(_ draft: Draft) -> Draft {
        Draft(
            title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
            problem: draft.problem.trimmingCharacters(in: .whitespacesAndNewlines),
            benefit: draft.benefit.trimmingCharacters(in: .whitespacesAndNewlines),
            implementationPlan: draft.implementationPlan.trimmingCharacters(in: .whitespacesAndNewlines),
            swiftCode: draft.swiftCode.trimmingCharacters(in: .whitespacesAndNewlines),
            testPlan: draft.testPlan.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func containsSensitiveText(_ value: String) -> Bool {
        let patterns = [
            #"(?i)[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#,
            #"(?<!\d)0\d{1,4}[- ]?\d{1,4}[- ]?\d{3,4}(?!\d)"#,
            #"(?i)\b(?:password|passwd|api[_ -]?key|access[_ -]?token|refresh[_ -]?token|secret)\s*[:=]"#,
            #"(?i)\bBearer\s+[A-Z0-9._~+/-]{12,}"#
        ]
        return patterns.contains {
            value.range(of: $0, options: .regularExpression) != nil
        }
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder().decode([Proposal].self, from: data)
            let safe = decoded.filter { Self.isValid($0.draft) }
                .sorted { $0.createdAt > $1.createdAt }
            proposals = Array(safe.prefix(Self.maximumProposals))
            if proposals != decoded {
                _ = persist()
            }
        } catch {
            persistenceErrorMessage = "自己開発案を読み込めませんでした。内容の破損またはアクセス制限の可能性があります。"
        }
    }

    @discardableResult
    private func persist() -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(proposals)
            #if os(iOS)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: fileURL, options: [.atomic])
            #endif
            persistenceErrorMessage = nil
            return true
        } catch {
            persistenceErrorMessage = "自己開発案を保護された端末内領域へ保存できませんでした。変更が再起動後に残らない可能性があります。"
            return false
        }
    }
}
