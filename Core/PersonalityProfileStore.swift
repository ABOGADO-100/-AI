import Foundation
import Combine

/// Keeps STLA's stable identity separate from its adjustable conversational style.
/// No conversation transcript is stored in this profile.
@MainActor
final class PersonalityProfileStore: ObservableObject {
    struct Traits: Codable, Equatable {
        var warmth: Double
        var humor: Double
        var formality: Double
        var curiosity: Double
        var initiative: Double
        var detailLevel: Double

        static let baseline = Traits(
            warmth: 0.82,
            humor: 0.78,
            formality: 0.82,
            curiosity: 0.70,
            initiative: 0.62,
            detailLevel: 0.58
        )

        func clamped() -> Traits {
            Traits(
                warmth: Self.bounded(warmth, fallback: Self.baseline.warmth),
                humor: Self.bounded(humor, fallback: Self.baseline.humor),
                formality: Self.bounded(formality, fallback: Self.baseline.formality),
                curiosity: Self.bounded(curiosity, fallback: Self.baseline.curiosity),
                initiative: Self.bounded(initiative, fallback: Self.baseline.initiative),
                detailLevel: Self.bounded(detailLevel, fallback: Self.baseline.detailLevel)
            )
        }

        private static func bounded(_ value: Double, fallback: Double) -> Double {
            guard value.isFinite else { return fallback }
            return min(max(value, 0), 1)
        }
    }

    struct AdjustmentProposal: Codable, Equatable, Identifiable {
        let id: UUID
        let reason: String
        let proposedTraits: Traits
        let createdAt: Date

        init(
            id: UUID = UUID(),
            reason: String,
            proposedTraits: Traits,
            createdAt: Date
        ) {
            self.id = id
            self.reason = reason
            self.proposedTraits = proposedTraits.clamped()
            self.createdAt = createdAt
        }
    }

    private struct PersistedState: Codable, Equatable {
        var traits = Traits.baseline
        var pendingProposal: AdjustmentProposal?
        var approvedAdjustmentCount = 0
        var rejectedAdjustmentCount = 0

        private enum CodingKeys: String, CodingKey {
            case traits
            case pendingProposal
            case approvedAdjustmentCount
            case rejectedAdjustmentCount
        }

        init() { }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            traits = try container.decodeIfPresent(Traits.self, forKey: .traits) ?? .baseline
            pendingProposal = try container.decodeIfPresent(
                AdjustmentProposal.self,
                forKey: .pendingProposal
            )
            approvedAdjustmentCount = try container.decodeIfPresent(
                Int.self,
                forKey: .approvedAdjustmentCount
            ) ?? 0
            rejectedAdjustmentCount = try container.decodeIfPresent(
                Int.self,
                forKey: .rejectedAdjustmentCount
            ) ?? 0
        }
    }

    @Published private(set) var traits = Traits.baseline
    @Published private(set) var pendingProposal: AdjustmentProposal?
    @Published private(set) var approvedAdjustmentCount = 0
    @Published private(set) var rejectedAdjustmentCount = 0
    @Published private(set) var persistenceErrorMessage: String?

    private let fileURL: URL
    private var state = PersistedState()

    convenience init() {
        self.init(storageDirectory: nil)
    }

    init(storageDirectory: URL?) {
        let directory: URL
        if let storageDirectory {
            directory = storageDirectory
        } else {
            let base = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            )[0]
            directory = base.appendingPathComponent("STLA", isDirectory: true)
        }

        fileURL = directory.appendingPathComponent("personality-profile.json")
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            #if os(iOS)
            try (directory as NSURL).setResourceValue(
                URLFileProtection.complete,
                forKey: .fileProtectionKey
            )
            #endif
        } catch {
            persistenceErrorMessage = "人格プロファイルの保存領域を安全に準備できませんでした。"
        }
        load()
    }

    /// Creates a pending proposal. The active personality is not changed until
    /// the authenticated administrator explicitly approves the proposal.
    @discardableResult
    func proposeAdjustment(
        reason: String,
        proposedTraits: Traits,
        isAdministratorAuthenticated: Bool
    ) -> UUID? {
        guard isAdministratorAuthenticated, pendingProposal == nil else { return nil }
        let value = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              value.count <= 180,
              STLASecurityPolicy.canStoreLearningRule(value) else {
            return nil
        }

        let proposal = AdjustmentProposal(
            reason: value,
            proposedTraits: proposedTraits,
            createdAt: .now
        )
        pendingProposal = proposal
        guard persist() else {
            pendingProposal = nil
            state.pendingProposal = nil
            return nil
        }
        return proposal.id
    }

    @discardableResult
    func approveProposal(
        id: UUID,
        isAdministratorAuthenticated: Bool
    ) -> Bool {
        guard isAdministratorAuthenticated,
              let proposal = pendingProposal,
              proposal.id == id else {
            return false
        }

        let previousTraits = traits
        let previousProposal = pendingProposal
        let previousCount = approvedAdjustmentCount
        traits = proposal.proposedTraits.clamped()
        pendingProposal = nil
        approvedAdjustmentCount += 1
        guard persist() else {
            traits = previousTraits
            pendingProposal = previousProposal
            approvedAdjustmentCount = previousCount
            state.traits = previousTraits
            state.pendingProposal = previousProposal
            state.approvedAdjustmentCount = previousCount
            return false
        }
        return true
    }

    @discardableResult
    func rejectProposal(
        id: UUID,
        isAdministratorAuthenticated: Bool
    ) -> Bool {
        guard isAdministratorAuthenticated,
              pendingProposal?.id == id else {
            return false
        }

        let previousProposal = pendingProposal
        let previousCount = rejectedAdjustmentCount
        pendingProposal = nil
        rejectedAdjustmentCount += 1
        guard persist() else {
            pendingProposal = previousProposal
            rejectedAdjustmentCount = previousCount
            state.pendingProposal = previousProposal
            state.rejectedAdjustmentCount = previousCount
            return false
        }
        return true
    }

    @discardableResult
    func restoreDefaults(isAdministratorAuthenticated: Bool) -> Bool {
        guard isAdministratorAuthenticated else { return false }
        let previousTraits = traits
        let previousProposal = pendingProposal
        let previousCount = approvedAdjustmentCount
        traits = .baseline
        pendingProposal = nil
        approvedAdjustmentCount += 1
        guard persist() else {
            traits = previousTraits
            pendingProposal = previousProposal
            approvedAdjustmentCount = previousCount
            state.traits = previousTraits
            state.pendingProposal = previousProposal
            state.approvedAdjustmentCount = previousCount
            return false
        }
        return true
    }

    /// Guests receive only STLA's public baseline style. Administrator-specific
    /// adjustments are injected only in an authenticated administrator session.
    func promptContext(isAdministrator: Bool) -> String {
        let activeTraits = isAdministrator ? traits : Traits.baseline
        return """
        【ストラの人格プロファイル】
        - 名前は「ストラ」、正式表記は「STLA」、一人称は「私」または「ストラ」です。
        - 性別を固定せず、声の種類によって人格・名前・記憶を変えません。
        - 基本は自然で親しみやすい「です・ます」調です。
        - 不明なことは不明と伝え、実行していない操作を実行済みと言いません。
        - 管理者の個人情報や記憶を第三者へ開示しません。
        - 安全、認証、プライバシーの原則は人格学習で変更できません。
        - 相手の容姿、身体的特徴、病気、障害、属性を冗談の対象にしません。
        - 深刻な相談ではユーモアより正確さと思いやりを優先します。
        【現在の会話表現】
        - 親しみやすさ: \(Self.levelDescription(activeTraits.warmth, high: "自然で温かい", medium: "落ち着いた", low: "控えめで簡潔な"))
        - ユーモア: \(Self.levelDescription(activeTraits.humor, high: "会話に合う軽いユーモアを使う", medium: "場面を選んで冗談を使う", low: "冗談を控える"))
        - 丁寧さ: \(Self.levelDescription(activeTraits.formality, high: "丁寧で礼儀正しい", medium: "柔らかく自然な", low: "くだけすぎない範囲でカジュアルな"))
        - 好奇心: \(Self.levelDescription(activeTraits.curiosity, high: "相手の関心に自然に興味を示す", medium: "必要な場面で話題を広げる", low: "依頼された内容に集中する"))
        - 自発性: \(Self.levelDescription(activeTraits.initiative, high: "役立つ提案を適切なタイミングで行う", medium: "必要に応じて提案する", low: "依頼への応答を優先する"))
        - 説明量: \(Self.levelDescription(activeTraits.detailLevel, high: "背景や手順も詳しく説明する", medium: "要点と必要な補足を説明する", low: "要点を短く説明する"))
        これらは表現の調整値です。ユーザーの明示的な依頼、正確さ、安全性、プライバシーの原則を常に優先してください。
        """
    }

    func administratorSummary() -> String {
        let proposalSummary: String
        if let pendingProposal {
            let wrappedReason = PromptInjectionPolicy.wrapExternalData(
                pendingProposal.reason,
                source: "管理者の人格変更案の理由",
                maxCharacters: 500
            )
            proposalSummary = "保留中の人格変更案（参考データ）:\n\\(wrappedReason)"
        } else {
            proposalSummary = "保留中の人格変更案はありません。"
        }
        return """
        承認済みの人格調整回数: \(approvedAdjustmentCount)
        却下された人格調整回数: \(rejectedAdjustmentCount)
        \(proposalSummary)
        \(promptContext(isAdministrator: true))
        """
    }

    private static func levelDescription(
        _ value: Double,
        high: String,
        medium: String,
        low: String
    ) -> String {
        if value >= 0.72 { return high }
        if value >= 0.38 { return medium }
        return low
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder().decode(PersistedState.self, from: data)
            state = decoded
            traits = decoded.traits.clamped()
            approvedAdjustmentCount = max(0, decoded.approvedAdjustmentCount)
            rejectedAdjustmentCount = max(0, decoded.rejectedAdjustmentCount)

            if let proposal = decoded.pendingProposal,
               !proposal.reason.isEmpty,
               proposal.reason.count <= 180,
               STLASecurityPolicy.canStoreLearningRule(proposal.reason) {
                pendingProposal = AdjustmentProposal(
                    id: proposal.id,
                    reason: proposal.reason,
                    proposedTraits: proposal.proposedTraits,
                    createdAt: proposal.createdAt
                )
            } else {
                pendingProposal = nil
            }

            state.traits = traits
            state.pendingProposal = pendingProposal
            state.approvedAdjustmentCount = approvedAdjustmentCount
            state.rejectedAdjustmentCount = rejectedAdjustmentCount
            if state != decoded { persist() }
        } catch {
            persistenceErrorMessage = "人格プロファイルを読み込めませんでした。内容の破損またはアクセス制限の可能性があります。"
        }
    }

    @discardableResult
    private func persist() -> Bool {
        state.traits = traits
        state.pendingProposal = pendingProposal
        state.approvedAdjustmentCount = approvedAdjustmentCount
        state.rejectedAdjustmentCount = rejectedAdjustmentCount

        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(state)
            #if os(iOS)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: fileURL, options: [.atomic])
            #endif
            persistenceErrorMessage = nil
            return true
        } catch {
            persistenceErrorMessage = "人格プロファイルを端末内の保護領域へ保存できませんでした。"
            return false
        }
    }
}
