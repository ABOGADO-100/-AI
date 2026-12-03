import Foundation
import BackgroundTasks

@MainActor
final class SocialFeedMonitor: ObservableObject {
    static let backgroundTaskIdentifier = "com.stla.ai.social-feed-refresh"

    @Published private(set) var isMonitoring = false
    @Published private(set) var lastUpdatedAt: Date?
    @Published private(set) var latestItems: [OnlineSearchResult] = []

    private let searchProvider: OnlineSearchProvider
    private let store: SocialTrendStore
    private var timer: Timer?
    private var isFetching = false

    init(
        searchProvider: OnlineSearchProvider = DuckDuckGoSearchProvider(),
        store: SocialTrendStore = SocialTrendStore()
    ) {
        self.searchProvider = searchProvider
        self.store = store
        self.latestItems = store.load()
    }

    func start() {
        guard !isMonitoring else { return }
        isMonitoring = true
        scheduleBackgroundRefresh()
        startForegroundPolling()
        Task { await refreshIfNeeded(force: true) }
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
            // iOS decides whether and when a background refresh runs.
        }
    }

    func handleBackgroundRefresh(_ task: BGAppRefreshTask) {
        scheduleBackgroundRefresh()

        task.expirationHandler = { [weak self] in
            self?.isFetching = false
        }

        Task { @MainActor [weak self] in
            guard let self else {
                task.setTaskCompleted(success: false)
                return
            }

            await self.refreshIfNeeded(force: true)
            task.setTaskCompleted(success: true)
        }
    }

    func refreshIfNeeded(force: Bool = false) async {
        guard !isFetching else { return }
        guard ConnectivityMonitor().status != .offline else { return }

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

            let deduplicated = deduplicate(collected).prefix(15)
            latestItems = Array(deduplicated)
            lastUpdatedAt = .now
            store.save(latestItems)
        } catch {
            // Background collection is best-effort; keep the last known snapshot.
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
            let key = item.url?.absoluteString ?? "(item.title)|(item.snippet)"
            guard !seen.contains(key) else { return false }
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
        guard let data = try? JSONEncoder().encode(values) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
