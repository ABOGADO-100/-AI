import Foundation
import Network

@MainActor
final class ConnectivityMonitor: ObservableObject {
    enum Status: Equatable {
        case offline
        case online
        case constrained

        var displayName: String {
            switch self {
            case .offline: return "オフライン"
            case .online: return "オンライン"
            case .constrained: return "制限付き"
            }
        }

        var systemImage: String {
            switch self {
            case .offline: return "wifi.slash"
            case .online: return "wifi"
            case .constrained: return "exclamationmark.triangle"
            }
        }
    }

    @Published private(set) var status: Status = .offline

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "STLA.NetworkMonitor")

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }

                if path.status != .satisfied {
                    self.status = .offline
                } else if path.isExpensive || path.isConstrained {
                    self.status = .constrained
                } else {
                    self.status = .online
                }
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}
