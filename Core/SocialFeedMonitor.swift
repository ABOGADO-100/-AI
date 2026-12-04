import Foundation
import BackgroundTasks

@MainActor
final class SocialFeedMonitor: ObservableObject {
    static let backgroundTaskIdentifier = "com.stla.ai.social-feed-refresh"
    static let shared = SocialFeedMonitor()

    @Published private(set) var isMonitoring = false
    @Published private(set) var lastUpdatedAt: Date?
    @Published private(set) var latestItems: [OnlineSearchResult] = []

    private let searchProvider: OnlineSearchProvider
    private let store: SocialTrendStore
    private var timer: Timer?
    private var isFetching = false

    private init(
        searchProvider: OnlineSearchProvider = DuckDuckGoSearchProvider(),
        store: SocialTrendStore = SocialTrendStore()
    ) {
        self.searchProvider = searchProvider
        self.store = store
        self.latestItems = store.load()
    }

    static func registerBackgroundTask() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: backgroundTaskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }

            Task { @MainActor in
                await shared.handleBackgroundRefresh(refreshTask)
            }
        }
    }

    func start() {
        guard !isMonitoring else { return }

        isMonitoring = true
        scheduleBackgroundRefresh()
        startForegroundPolling()

        Task { @MainActor in
            await refreshIfNeeded(force: true)
        }
    }

    func stop() {
        isMonitoring = false
        timer?.invalidate()
        timer = nil
    }

    func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(
            identifier: Self.backgroundTaskIdentifier
        )
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)

        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // iOS controls the actual launch time and may defer the request.
        }
    }

    private func handleBackgroundRefresh(_ task: BGAppRefreshTask) async {
        scheduleBackgroundRefresh()

        task.expirationHandler = { [weak self] in
            self?.isFetching = false
        }

        await refreshIfNeeded(force: true)
        task.setTaskCompleted(success: true)
    }

    func context() -> String {
        guard !latestItems.isEmpty else { return "" }

        return latestItems.prefix(10).enumerated().map { index, item in
            let source = item.url?.absoluteString ?? "情報源URLなし"
            return "\(index + 1). \(item.title)\n\(item.snippet)\n情報源: \(source)"
        }.joined(separator: "\n\n")
    }

    func refreshIfNeeded(force: Bool = false) async {
        guard !isFetching else { return }

        if !force,
           let lastUpdatedAt,
           Date().timeIntervalSince(lastUpdatedAt) < 15 * 60 {
            return
        }

        isFetching = true
        defer { isFetching = false }

        do {
            let queries = [
                "最新 話題 トレンド",
                "SNS トレンド 日本",
                "ネット ミーム 話題",
                "TikTok トレンド",
                "Instagram トレンド"
            ]

            var collected: [OnlineSearchResult] = []

            for query in queries {
                let results = try await searchProvider.search(query: query)
                collected.append(contentsOf: results.prefix(3))
            }

            let deduplicated = deduplicate(collected)
            latestItems = Array(deduplicated.prefix(15))
            lastUpdatedAt = .now
            store.save(latestItems)
        } catch {
            // Keep the last successful snapshot when a refresh fails.
        }
    }

    private func startForegroundPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
            guard let self else { return }

            Task { @MainActor in
                await self.refreshIfNeeded()
            }
        }
    }

    private func deduplicate(_ items: [OnlineSearchResult]) -> [OnlineSearchResult] {
        var seen = Set<String>()

        return items.filter { item in
            let key = item.url?.absoluteString ?? "\(item.title)|\(item.snippet)"

            guard !seen.contains(key) else {
                return false
            }

            seen.insert(key)
            return true
        }
    }
}

struct SocialTrendStore {
    private let fileURL: URL

    init() {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0]

        let directory = base.appendingPathComponent("STLA", isDirectory: true)

        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        fileURL = directory.appendingPathComponent("social-trends.json")
    }

    func load() -> [OnlineSearchResult] {
        guard let data = try? Data(contentsOf: fileURL),
              let values = try? JSONDecoder().decode([OnlineSearchResult].self, from: data) else {
            return []
        }

        return values
    }

    func save(_ values: [OnlineSearchResult]) {
        guard let data = try? JSONEncoder().encode(values) else {
            return
        }

        try? data.write(to: fileURL, options: .atomic)
    }
}
