import Foundation
import Combine

@MainActor
final class MemoryStore: ObservableObject {
    enum MemoryKind: String, Codable {
        case general
        case humor
        case preference
    }

    struct Memory: Codable, Identifiable, Equatable {
        let id: UUID
        let text: String
        let kind: MemoryKind
        let createdAt: Date
        let lastUsedAt: Date?
        let useCount: Int

        init(
            id: UUID = UUID(),
            text: String,
            kind: MemoryKind = .general,
            createdAt: Date = .now,
            lastUsedAt: Date? = nil,
            useCount: Int = 0
        ) {
            self.id = id
            self.text = text
            self.kind = kind
            self.createdAt = createdAt
            self.lastUsedAt = lastUsedAt
            self.useCount = useCount
        }
    }

    @Published private(set) var memories: [Memory] = []
    @Published private(set) var mediumTermMemories: [Memory] = []

    private let fileURL: URL
    private let mediumTermFileURL: URL
    private let mediumTermLifetime: TimeInterval = 14 * 24 * 60 * 60

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("STLA", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? (directory as NSURL).setResourceValue(URLFileProtection.complete, forKey: .fileProtectionKey)
        self.fileURL = directory.appendingPathComponent("memories.json")
        self.mediumTermFileURL = directory.appendingPathComponent("medium-term-memories.json")
        load()
        loadMediumTerm()
        pruneMediumTerm()
    }

    func add(_ text: String, kind: MemoryKind = .general) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, STLASecurityPolicy.canStoreLongTermMemory(value) else { return }

        let normalized = value.lowercased()
        if let index = memories.firstIndex(where: { $0.text.lowercased() == normalized }) {
            let existing = memories[index]
            memories[index] = Memory(
                id: existing.id,
                text: existing.text,
                kind: kind == .general ? existing.kind : kind,
                createdAt: existing.createdAt,
                lastUsedAt: .now,
                useCount: existing.useCount + 1
            )
        } else {
            memories.append(Memory(text: value, kind: kind))
        }

        memories = Array(memories.sorted { $0.createdAt < $1.createdAt }.suffix(200))
        save()
    }

    /// Allows STLA itself to propose a durable memory after internally judging
    /// that it is useful. The same privacy filter applies as for user-requested memory.
    func addAIJudgedMemory(_ text: String, kind: MemoryKind = .general) {
        add(text, kind: kind)
    }

    func forget(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }

        memories.removeAll {
            $0.text.localizedCaseInsensitiveContains(value)
        }
        save()
    }

    func clear() {
        memories.removeAll()
        save()
    }

    func addMediumTerm(_ text: String, kind: MemoryKind = .general) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, STLASecurityPolicy.canStoreLongTermMemory(value) else { return }

        let normalized = value.lowercased()
        if let index = mediumTermMemories.firstIndex(where: { $0.text.lowercased() == normalized }) {
            let existing = mediumTermMemories[index]
            mediumTermMemories[index] = Memory(
                id: existing.id,
                text: existing.text,
                kind: kind == .general ? existing.kind : kind,
                createdAt: existing.createdAt,
                lastUsedAt: .now,
                useCount: existing.useCount + 1
            )
        } else {
            mediumTermMemories.append(Memory(text: value, kind: kind))
        }

        mediumTermMemories = Array(mediumTermMemories.sorted { $0.createdAt < $1.createdAt }.suffix(100))
        saveMediumTerm()
    }

    func mediumTermContext(limit: Int = 12) -> String {
        pruneMediumTerm()
        return rankedMemories(from: mediumTermMemories, limit: limit)
            .map { "- [中期] \($0.text)" }
            .joined(separator: "\n")
    }

    func dailyMediumTermContext(now: Date = .now, calendar: Calendar = .current) -> String {
        pruneMediumTerm()
        let start = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return "" }

        return mediumTermMemories
            .filter { $0.createdAt >= start && $0.createdAt < end }
            .sorted { $0.createdAt < $1.createdAt }
            .map { "- [\($0.createdAt.formatted(date: .omitted, time: .shortened))] \($0.text)" }
            .joined(separator: "\n")
    }

    func forgetMediumTerm(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        mediumTermMemories.removeAll { $0.text.localizedCaseInsensitiveContains(value) }
        saveMediumTerm()
    }

    func context(limit: Int = 12) -> String {
        rankedMemories(limit: limit)
            .map { "- [\($0.kind.rawValue)] \($0.text)" }
            .joined(separator: "\n")
    }

    func humorContext(limit: Int = 16) -> String {
        rankedMemories(limit: limit, kinds: [.humor])
            .map { "- \($0.text)" }
            .joined(separator: "\n")
    }

    func markUsed(texts: [String]) {
        let targets = Set(texts.map { $0.lowercased() })
        guard !targets.isEmpty else { return }

        memories = memories.map { memory in
            guard targets.contains(memory.text.lowercased()) else { return memory }
            return Memory(
                id: memory.id,
                text: memory.text,
                kind: memory.kind,
                createdAt: memory.createdAt,
                lastUsedAt: .now,
                useCount: memory.useCount + 1
            )
        }
        save()
    }

    private func rankedMemories(
        limit: Int,
        kinds: Set<MemoryKind>? = nil
    ) -> [Memory] {
        rankedMemories(from: memories, limit: limit, kinds: kinds)
    }

    private func rankedMemories(
        from source: [Memory],
        limit: Int,
        kinds: Set<MemoryKind>? = nil
    ) -> [Memory] {
        source
            .filter { kinds?.contains($0.kind) ?? true }
            .sorted {
                let lhsScore = score($0)
                let rhsScore = score($1)
                if lhsScore == rhsScore {
                    return $0.createdAt > $1.createdAt
                }
                return lhsScore > rhsScore
            }
            .prefix(max(0, limit))
            .map { $0 }
    }

    private func score(_ memory: Memory) -> Double {
        let recency: Double
        if let lastUsedAt = memory.lastUsedAt {
            let elapsedSeconds = Date().timeIntervalSince(lastUsedAt)
            let elapsedDays = elapsedSeconds / 86_400.0
            recency = max(0.0, 1.0 - elapsedDays / 30.0)
        } else {
            recency = 0.0
        }

        let usageScore = Double(memory.useCount) * 0.25
        let humorBonus: Double = memory.kind == .humor ? 0.5 : 0.0
        return usageScore + recency + humorBonus
    }

    private func loadMediumTerm() {
        guard let data = try? Data(contentsOf: mediumTermFileURL),
              let decoded = try? JSONDecoder().decode([Memory].self, from: data) else {
            return
        }
        mediumTermMemories = decoded.filter { STLASecurityPolicy.canStoreLongTermMemory($0.text) }
        if mediumTermMemories.count != decoded.count { saveMediumTerm() }
    }

    private func pruneMediumTerm() {
        let cutoff = Date().addingTimeInterval(-mediumTermLifetime)
        let before = mediumTermMemories.count
        mediumTermMemories.removeAll { $0.createdAt < cutoff }
        if mediumTermMemories.count != before {
            saveMediumTerm()
        }
    }

    private func saveMediumTerm() {
        guard let data = try? JSONEncoder().encode(mediumTermMemories) else { return }
        try? data.write(to: mediumTermFileURL, options: [.atomic, .completeFileProtection])
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }

        if let decoded = try? JSONDecoder().decode([Memory].self, from: data) {
            memories = decoded.filter { STLASecurityPolicy.canStoreLongTermMemory($0.text) }
            if memories.count != decoded.count { save() }
            return
        }

        // Backward compatibility with the original v1 memory format.
        struct LegacyMemory: Codable {
            let id: UUID
            let text: String
            let createdAt: Date
        }

        if let legacy = try? JSONDecoder().decode([LegacyMemory].self, from: data) {
            memories = legacy
                .filter { STLASecurityPolicy.canStoreLongTermMemory($0.text) }
                .map { Memory(id: $0.id, text: $0.text, createdAt: $0.createdAt) }
            save()
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(memories) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }
}
