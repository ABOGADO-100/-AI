import Foundation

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

    private let fileURL: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("STLA", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent("memories.json")
        load()
    }

    func add(_ text: String, kind: MemoryKind = .general) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }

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

    func context(limit: Int = 12) -> String {
        rankedMemories(limit: limit)
            .map { "- [($0.kind.rawValue)] ($0.text)" }
            .joined(separator: "
")
    }

    func humorContext(limit: Int = 16) -> String {
        rankedMemories(limit: limit, kinds: [.humor])
            .map { "- ($0.text)" }
            .joined(separator: "
")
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
        memories
            .filter { kinds?.contains($0.kind) ?? true }
            .sorted {
                let lhsScore = score($0)
                let rhsScore = score($1)
                if lhsScore == rhsScore {
                    return $0.createdAt > $1.createdAt
                }
                return lhsScore > rhsScore
            }
            .prefix(limit)
            .map { $0 }
    }

    private func score(_ memory: Memory) -> Double {
        let recency = memory.lastUsedAt.map {
            max(0, 1 - Date().timeIntervalSince($0) / (60 * 60 * 24 * 30))
        } ?? 0
        return Double(memory.useCount) * 0.25 + recency + (memory.kind == .humor ? 0.5 : 0)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }

        if let decoded = try? JSONDecoder().decode([Memory].self, from: data) {
            memories = decoded
            return
        }

        // Backward compatibility with the original v1 memory format.
        struct LegacyMemory: Codable {
            let id: UUID
            let text: String
            let createdAt: Date
        }

        if let legacy = try? JSONDecoder().decode([LegacyMemory].self, from: data) {
            memories = legacy.map {
                Memory(id: $0.id, text: $0.text, createdAt: $0.createdAt)
            }
            save()
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(memories) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
