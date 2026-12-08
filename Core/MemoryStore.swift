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
    @Published private(set) var persistenceErrorMessage: String?

    private var persistenceErrors: [String: String] = [:]

    private let fileURL: URL
    private let mediumTermFileURL: URL
    private let mediumTermLifetime: TimeInterval = 14 * 24 * 60 * 60
    private let now: () -> Date

    convenience init() {
        self.init(storageDirectory: nil)
    }

    /// Injectable storage and clock keep persistence/expiry tests isolated from real user data.
    init(storageDirectory: URL?, now: @escaping () -> Date = { Date() }) {
        let directory: URL
        if let storageDirectory {
            directory = storageDirectory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            directory = base.appendingPathComponent("STLA", isDirectory: true)
        }

        self.now = now
        self.fileURL = directory.appendingPathComponent("memories.json")
        self.mediumTermFileURL = directory.appendingPathComponent("medium-term-memories.json")

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            #if os(iOS)
            try (directory as NSURL).setResourceValue(URLFileProtection.complete, forKey: .fileProtectionKey)
            #endif
        } catch {
            recordPersistenceFailure(
                key: "directory",
                message: "記憶の保存領域を安全に準備できませんでした。記憶の変更が保存されない可能性があります。"
            )
        }
        load()
        loadMediumTerm()
        pruneMediumTerm()
    }

    func add(_ text: String, kind: MemoryKind = .general) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, STLASecurityPolicy.canStoreLongTermMemory(value) else { return }

        let normalized = Self.normalizedMemoryKey(value)
        guard !normalized.isEmpty else { return }
        if let index = memories.firstIndex(where: {
            Self.normalizedMemoryKey($0.text) == normalized
        }) {
            let existing = memories[index]
            memories[index] = Memory(
                id: existing.id,
                text: existing.text,
                kind: kind == .general ? existing.kind : kind,
                createdAt: existing.createdAt,
                lastUsedAt: now(),
                useCount: existing.useCount + 1
            )
        } else {
            memories.append(Memory(text: value, kind: kind, createdAt: now()))
        }

        memories = Self.mergeDuplicateMemories(memories)
        memories = Array(
            rankedMemories(from: memories, limit: 200)
                .sorted { $0.createdAt < $1.createdAt }
        )
        save()
    }

    /// Allows STLA itself to propose a durable memory after internally judging
    /// that it is useful. The same privacy filter applies as for user-requested memory.
    func addAIJudgedMemory(_ text: String, kind: MemoryKind = .general) {
        add(text, kind: kind)
    }

    /// Removes a matching item from both long-term and medium-term memory.
    func forget(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }

        let normalized = Self.normalizedMemoryKey(value)
        let previousLongTermCount = memories.count
        let previousMediumTermCount = mediumTermMemories.count

        // Exact matching avoids deleting unrelated memories when a short word is requested.
        memories.removeAll { Self.normalizedMemoryKey($0.text) == normalized }
        mediumTermMemories.removeAll { Self.normalizedMemoryKey($0.text) == normalized }

        if memories.count != previousLongTermCount {
            save()
        }
        if mediumTermMemories.count != previousMediumTermCount {
            saveMediumTerm()
        }
    }

    func forget(id: UUID) {
        let previousLongTermCount = memories.count
        let previousMediumTermCount = mediumTermMemories.count
        memories.removeAll { $0.id == id }
        mediumTermMemories.removeAll { $0.id == id }
        if memories.count != previousLongTermCount { save() }
        if mediumTermMemories.count != previousMediumTermCount { saveMediumTerm() }
    }

    /// Updates one item without changing its identity or original creation date.
    /// Returns false when the text is unsafe, empty, or duplicates another item.
    @discardableResult
    func update(id: UUID, to text: String, kind: MemoryKind? = nil) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, STLASecurityPolicy.canStoreLongTermMemory(value) else { return false }

        if let index = memories.firstIndex(where: { $0.id == id }) {
            guard !memories.contains(where: {
                $0.id != id && Self.normalizedMemoryKey($0.text) == Self.normalizedMemoryKey(value)
            }) else {
                return false
            }
            let existing = memories[index]
            memories[index] = Memory(
                id: existing.id,
                text: value,
                kind: kind ?? existing.kind,
                createdAt: existing.createdAt,
                lastUsedAt: now(),
                useCount: existing.useCount
            )
            save()
            return true
        }

        if let index = mediumTermMemories.firstIndex(where: { $0.id == id }) {
            guard !mediumTermMemories.contains(where: {
                $0.id != id && Self.normalizedMemoryKey($0.text) == Self.normalizedMemoryKey(value)
            }) else {
                return false
            }
            let existing = mediumTermMemories[index]
            mediumTermMemories[index] = Memory(
                id: existing.id,
                text: value,
                kind: kind ?? existing.kind,
                createdAt: existing.createdAt,
                lastUsedAt: now(),
                useCount: existing.useCount
            )
            saveMediumTerm()
            return true
        }

        return false
    }

    func clear() {
        memories.removeAll()
        save()
    }

    func clearMediumTerm() {
        mediumTermMemories.removeAll()
        saveMediumTerm()
    }

    func clearAll() {
        memories.removeAll()
        mediumTermMemories.removeAll()
        save()
        saveMediumTerm()
    }

    func addMediumTerm(_ text: String, kind: MemoryKind = .general) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, STLASecurityPolicy.canStoreLongTermMemory(value) else { return }

        let normalized = Self.normalizedMemoryKey(value)
        guard !normalized.isEmpty else { return }
        if let index = mediumTermMemories.firstIndex(where: {
            Self.normalizedMemoryKey($0.text) == normalized
        }) {
            let existing = mediumTermMemories[index]
            mediumTermMemories[index] = Memory(
                id: existing.id,
                text: existing.text,
                kind: kind == .general ? existing.kind : kind,
                createdAt: existing.createdAt,
                lastUsedAt: now(),
                useCount: existing.useCount + 1
            )
        } else {
            mediumTermMemories.append(Memory(text: value, kind: kind, createdAt: now()))
        }

        mediumTermMemories = Self.mergeDuplicateMemories(mediumTermMemories)
        mediumTermMemories = Array(
            mediumTermMemories
                .sorted { ($0.lastUsedAt ?? $0.createdAt) < ($1.lastUsedAt ?? $1.createdAt) }
                .suffix(100)
        )
        saveMediumTerm()
    }

    func mediumTermContext(limit: Int = 12) -> String {
        pruneMediumTerm()
        let selected = rankedMemories(from: mediumTermMemories, limit: limit)
        markUsed(texts: selected.map(\.text))
        return selected.map { "- [中期] \($0.text)" }.joined(separator: "\n")
    }

    func dailyMediumTermContext(now: Date = .now, calendar: Calendar = .current) -> String {
        pruneMediumTerm()
        let start = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return "" }

        return mediumTermMemories
            .filter {
                let recordedAt = $0.lastUsedAt ?? $0.createdAt
                return recordedAt >= start && recordedAt < end
            }
            .sorted {
                ($0.lastUsedAt ?? $0.createdAt) < ($1.lastUsedAt ?? $1.createdAt)
            }
            .map { memory in
                let recordedAt = memory.lastUsedAt ?? memory.createdAt
                return "- [\(recordedAt.formatted(date: .omitted, time: .shortened))] \(memory.text)"
            }
            .joined(separator: "\n")
    }

    func forgetMediumTerm(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let normalized = Self.normalizedMemoryKey(value)
        let previousCount = mediumTermMemories.count
        mediumTermMemories.removeAll { Self.normalizedMemoryKey($0.text) == normalized }
        if mediumTermMemories.count != previousCount { saveMediumTerm() }
    }

    func context(limit: Int = 12) -> String {
        let selected = rankedMemories(limit: limit)
        markUsed(texts: selected.map(\.text))
        return selected.map { "- [\($0.kind.rawValue)] \($0.text)" }.joined(separator: "\n")
    }

    func humorContext(limit: Int = 16) -> String {
        let selected = rankedMemories(limit: limit, kinds: [.humor])
        markUsed(texts: selected.map(\.text))
        return selected.map { "- \($0.text)" }.joined(separator: "\n")
    }

    func markUsed(texts: [String]) {
        let targets = Set(texts.map { Self.normalizedMemoryKey($0) })
        guard !targets.isEmpty else { return }

        var longTermChanged = false
        memories = memories.map { memory in
            guard targets.contains(Self.normalizedMemoryKey(memory.text)) else { return memory }
            longTermChanged = true
            return Memory(
                id: memory.id,
                text: memory.text,
                kind: memory.kind,
                createdAt: memory.createdAt,
                lastUsedAt: now(),
                useCount: memory.useCount + 1
            )
        }

        var mediumTermChanged = false
        mediumTermMemories = mediumTermMemories.map { memory in
            guard targets.contains(Self.normalizedMemoryKey(memory.text)) else { return memory }
            mediumTermChanged = true
            return Memory(
                id: memory.id,
                text: memory.text,
                kind: memory.kind,
                createdAt: memory.createdAt,
                lastUsedAt: now(),
                useCount: memory.useCount + 1
            )
        }

        if longTermChanged { save() }
        if mediumTermChanged { saveMediumTerm() }
    }

    private static func normalizedMemoryKey(_ text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        let scalars = folded.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0)
        }
        return String(String.UnicodeScalarView(scalars)).lowercased()
    }

    /// Collapses exact normalized duplicates without merging merely similar memories.
    /// Keeps the earliest identity/date, strongest category, newest activity, and max usage.
    private static func mergeDuplicateMemories(_ source: [Memory]) -> [Memory] {
        var merged: [String: Memory] = [:]
        for memory in source.sorted(by: { $0.createdAt < $1.createdAt }) {
            let key = normalizedMemoryKey(memory.text)
            guard !key.isEmpty else { continue }
            guard let existing = merged[key] else {
                merged[key] = memory
                continue
            }

            let preferredKind: MemoryKind
            if existing.kind == .preference || memory.kind == .preference {
                preferredKind = .preference
            } else if existing.kind == .humor || memory.kind == .humor {
                preferredKind = .humor
            } else {
                preferredKind = .general
            }
            let preferredText = memory.text.count > existing.text.count ? memory.text : existing.text
            let latestUse: Date?
            switch (existing.lastUsedAt, memory.lastUsedAt) {
            case let (lhs?, rhs?): latestUse = max(lhs, rhs)
            case let (lhs?, nil): latestUse = lhs
            case let (nil, rhs?): latestUse = rhs
            case (nil, nil): latestUse = nil
            }
            merged[key] = Memory(
                id: existing.id,
                text: preferredText,
                kind: preferredKind,
                createdAt: min(existing.createdAt, memory.createdAt),
                lastUsedAt: latestUse,
                useCount: max(existing.useCount, memory.useCount)
            )
        }
        return merged.values.sorted { $0.createdAt < $1.createdAt }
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
        let activityDate = memory.lastUsedAt ?? memory.createdAt
        let elapsedDays = max(0, now().timeIntervalSince(activityDate) / 86_400.0)
        let recency = max(0.0, 1.0 - elapsedDays / 45.0)
        let usageScore = log1p(Double(max(0, memory.useCount))) * 0.45
        let kindBonus: Double
        switch memory.kind {
        case .preference: kindBonus = 1.0
        case .humor: kindBonus = 0.35
        case .general: kindBonus = 0.0
        }
        return usageScore + recency + kindBonus
    }

    private func loadMediumTerm() {
        guard FileManager.default.fileExists(atPath: mediumTermFileURL.path) else { return }

        do {
            let data = try Data(contentsOf: mediumTermFileURL)
            guard let decoded = try? JSONDecoder().decode([Memory].self, from: data) else {
                recordPersistenceFailure(
                    key: "mediumTermRead",
                    message: "中期記憶ファイルを読み込めませんでした。内容の破損または形式の不一致の可能性があります。"
                )
                return
            }
            let safeMemories = Self.mergeDuplicateMemories(
                decoded.filter { STLASecurityPolicy.canStoreLongTermMemory($0.text) }
            )
            mediumTermMemories = Array(
                safeMemories
                    .sorted { ($0.lastUsedAt ?? $0.createdAt) < ($1.lastUsedAt ?? $1.createdAt) }
                    .suffix(100)
            )
            if mediumTermMemories != decoded { saveMediumTerm() }
        } catch {
            recordPersistenceFailure(
                key: "mediumTermRead",
                message: "中期記憶を端末から読み込めませんでした。端末の空き容量やアクセス状態を確認してください。"
            )
        }
    }

    private func pruneMediumTerm() {
        let cutoff = now().addingTimeInterval(-mediumTermLifetime)
        let before = mediumTermMemories.count
        mediumTermMemories.removeAll { ($0.lastUsedAt ?? $0.createdAt) < cutoff }
        if mediumTermMemories.count != before {
            saveMediumTerm()
        }
    }

    private func saveMediumTerm() {
        persist(mediumTermMemories, to: mediumTermFileURL, key: "mediumTerm")
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }

        do {
            let data = try Data(contentsOf: fileURL)
            if let decoded = try? JSONDecoder().decode([Memory].self, from: data) {
                let safeMemories = Self.mergeDuplicateMemories(
                    decoded.filter { STLASecurityPolicy.canStoreLongTermMemory($0.text) }
                )
                memories = Array(
                    rankedMemories(from: safeMemories, limit: 200)
                        .sorted { $0.createdAt < $1.createdAt }
                )
                if memories != decoded { save() }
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
            } else {
                recordPersistenceFailure(
                    key: "longTermRead",
                    message: "長期記憶ファイルを読み込めませんでした。内容の破損または形式の不一致の可能性があります。"
                )
            }
        } catch {
            recordPersistenceFailure(
                key: "longTermRead",
                message: "長期記憶を端末から読み込めませんでした。端末の空き容量やアクセス状態を確認してください。"
            )
        }
    }

    private func save() {
        persist(memories, to: fileURL, key: "longTerm")
    }

    private func persist(_ values: [Memory], to url: URL, key: String) {
        do {
            let data = try JSONEncoder().encode(values)
            #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: url, options: [.atomic])
            #endif
            persistenceErrors.removeValue(forKey: key)
            persistenceErrors.removeValue(forKey: "\(key)Read")
            refreshPersistenceErrorMessage()
        } catch {
            recordPersistenceFailure(
                key: key,
                message: "記憶を端末内の保護された領域へ保存できませんでした。変更が再起動後に残らない可能性があります。"
            )
        }
    }

    private func recordPersistenceFailure(key: String, message: String) {
        persistenceErrors[key] = message
        refreshPersistenceErrorMessage()
    }

    private func refreshPersistenceErrorMessage() {
        let messages = Array(Set(persistenceErrors.values))
        persistenceErrorMessage = messages.isEmpty ? nil : messages.joined(separator: "\n")
    }
}
