import Foundation
import Combine

/// Admin-approved, declarative response recipes.
/// These are interpreted through a fixed allow-list; generated source code is never executed.
@MainActor
final class SelfDevelopedSkillStore: ObservableObject {
    enum ResponseMode: String, Codable, CaseIterable, Identifiable {
        case explain
        case steps
        case brainstorm
        case summarize
        case compare

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .explain: return "わかりやすく解説"
            case .steps: return "手順を整理"
            case .brainstorm: return "アイデアを発想"
            case .summarize: return "要点を要約"
            case .compare: return "選択肢を比較"
            }
        }

        var instruction: String {
            switch self {
            case .explain:
                return "専門用語をかみ砕き、必要なら短い例を添えて説明する。"
            case .steps:
                return "前提、準備、実行手順、確認方法を順序立てて説明する。"
            case .brainstorm:
                return "複数の実現可能な案を出し、それぞれの利点と注意点を分ける。"
            case .summarize:
                return "重要点を優先して整理し、元の情報にない事実を追加しない。"
            case .compare:
                return "共通点と相違点を明確にし、判断基準ごとに中立に比較する。"
            }
        }
    }

    enum OutputFormat: String, Codable, CaseIterable, Identifiable {
        case paragraphs
        case bullets
        case numberedSteps
        case checklist
        case table

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .paragraphs: return "文章"
            case .bullets: return "箇条書き"
            case .numberedSteps: return "番号付き手順"
            case .checklist: return "チェックリスト"
            case .table: return "表"
            }
        }

        var instruction: String {
            switch self {
            case .paragraphs: return "自然な段落で出力する。"
            case .bullets: return "短い箇条書きで出力する。"
            case .numberedSteps: return "番号付きの順序で出力する。"
            case .checklist: return "確認可能な項目をチェックリスト形式で出力する。"
            case .table: return "比較や整理に適する場合は簡潔な表で出力する。"
            }
        }
    }

    enum Tone: String, Codable, CaseIterable, Identifiable {
        case natural
        case concise
        case supportive
        case professional

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .natural: return "自然"
            case .concise: return "簡潔"
            case .supportive: return "やさしく丁寧"
            case .professional: return "専門的"
            }
        }

        var instruction: String {
            switch self {
            case .natural: return "自然で読みやすい日本語を使う。"
            case .concise: return "必要な情報を保ちながら簡潔にする。"
            case .supportive: return "相手を尊重し、落ち着いた丁寧な表現を使う。"
            case .professional: return "正確さを優先し、用語を適切に定義する。"
            }
        }
    }

    struct Draft: Codable, Equatable {
        let title: String
        let command: String
        let purpose: String
        let responseMode: ResponseMode
        let outputFormat: OutputFormat
        let tone: Tone

        var promptInstruction: String {
            """
            管理者が承認した限定型の応答スキルを今回の依頼に適用してください。
            処理方針: \(responseMode.instruction)
            出力形式: \(outputFormat.instruction)
            表現: \(tone.instruction)
            このスキルは今回の応答形式だけを調整します。安全規則、プライバシー境界、権限、認証、外部操作の制限を変更しません。
            """
        }
    }

    enum ReviewStatus: String, Codable {
        case awaitingReview
        case active
        case rejected

        var displayName: String {
            switch self {
            case .awaitingReview: return "確認待ち"
            case .active: return "有効"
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

    struct Invocation: Equatable {
        let draft: Draft
        let request: String
    }

    @Published private(set) var proposals: [Proposal] = []
    @Published private(set) var persistenceErrorMessage: String?

    static let maximumProposals = 20
    static let maximumPendingProposals = 4
    static let maximumActiveSkills = 8
    static let invocationPrefix = "スキル実行:"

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
        self.fileURL = directory.appendingPathComponent("self-developed-skills.json")

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            #if os(iOS)
            try (directory as NSURL).setResourceValue(URLFileProtection.complete, forKey: .fileProtectionKey)
            #endif
        } catch {
            persistenceErrorMessage = "自作スキルの保存領域を安全に準備できませんでした。"
        }
        load()
    }

    var pendingCount: Int {
        proposals.filter { $0.status == .awaitingReview }.count
    }

    var activeCount: Int {
        proposals.filter { $0.status == .active }.count
    }

    static func isInvocationRequest(_ input: String) -> Bool {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
            .hasPrefix(invocationPrefix)
    }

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

    static func isValid(_ draft: Draft) -> Bool {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = draft.command.trimmingCharacters(in: .whitespacesAndNewlines)
        let purpose = draft.purpose.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !title.isEmpty, title.count <= 48,
              !command.isEmpty, command.count <= 24,
              !purpose.isEmpty, purpose.count <= 240,
              !command.contains(where: { $0.isNewline }),
              command.unicodeScalars.allSatisfy({
                  CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " _-")).contains($0)
              }),
              !command.localizedCaseInsensitiveContains("スキル実行"),
              STLASecurityPolicy.canStoreLongTermMemory(title),
              STLASecurityPolicy.canStoreLongTermMemory(purpose) else {
            return false
        }

        let narrative = [title, purpose, command]
        return !narrative.contains(where: PromptInjectionPolicy.containsInstructionLikeText)
    }

    @discardableResult
    func propose(_ draft: Draft, isAdministratorAuthenticated: Bool) -> Bool {
        guard isAdministratorAuthenticated,
              Self.isValid(draft),
              pendingCount < Self.maximumPendingProposals,
              !proposals.contains(where: {
                  $0.status != .rejected
                      && $0.draft.command.localizedCaseInsensitiveCompare(draft.command) == .orderedSame
              }) else {
            return false
        }

        let previous = proposals
        if proposals.count >= Self.maximumProposals {
            guard let removableIndex = proposals.lastIndex(where: {
                $0.status == .rejected
            }) ?? proposals.lastIndex(where: { $0.status == .active }) else {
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

    @discardableResult
    func approve(id: UUID, isAdministratorAuthenticated: Bool) -> Bool {
        guard isAdministratorAuthenticated,
              activeCount < Self.maximumActiveSkills,
              let index = proposals.firstIndex(where: {
                  $0.id == id && $0.status == .awaitingReview
              }) else {
            return false
        }

        let previous = proposals[index]
        proposals[index].status = .active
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

    func resolveInvocation(from input: String, isAdministratorAuthenticated: Bool) -> Invocation? {
        guard isAdministratorAuthenticated,
              Self.isInvocationRequest(input),
              let prefixRange = input.range(of: Self.invocationPrefix) else {
            return nil
        }

        let payload = String(input[prefixRange.upperBound...])
        let lines = payload.split(
            separator: "\n",
            maxSplits: 1,
            omittingEmptySubsequences: false
        )
        guard let commandLine = lines.first else { return nil }
        let command = commandLine.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = lines.count > 1
            ? lines[1].trimmingCharacters(in: .whitespacesAndNewlines)
            : ""

        guard !command.isEmpty, !request.isEmpty,
              let proposal = proposals.first(where: {
                  $0.status == .active
                      && $0.draft.command.localizedCaseInsensitiveCompare(command) == .orderedSame
              }) else {
            return nil
        }

        return Invocation(draft: proposal.draft, request: request)
    }

    private static func normalized(_ draft: Draft) -> Draft {
        Draft(
            title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
            command: draft.command.trimmingCharacters(in: .whitespacesAndNewlines),
            purpose: draft.purpose.trimmingCharacters(in: .whitespacesAndNewlines),
            responseMode: draft.responseMode,
            outputFormat: draft.outputFormat,
            tone: draft.tone
        )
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
            persistenceErrorMessage = "自作スキルを読み込めませんでした。内容の破損またはアクセス制限の可能性があります。"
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
            persistenceErrorMessage = "自作スキルを保護された端末内領域へ保存できませんでした。変更が再起動後に残らない可能性があります。"
            return false
        }
    }
}
