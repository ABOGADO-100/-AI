import Foundation

@MainActor
final class MemoryStore: ObservableObject {
    struct Memory: Codable, Identifiable, Equatable {
        let id: UUID
        let text: String
        let createdAt: Date

        init(id: UUID = UUID(), text: String, createdAt: Date = .now) {
            self.id = id
            self.text = text
            self.createdAt = createdAt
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

    func add(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }

        memories.append(Memory(text: value))
        memories = Array(memories.suffix(50))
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

    func context(limit: Int = 8) -> String {
        memories
            .suffix(limit)
            .map { "- " + $0.text }
            .joined(separator: "\n")
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Memory].self, from: data) else {
            return
        }
        memories = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(memories) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
