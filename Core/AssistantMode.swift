import Foundation

enum AssistantMode: Equatable {
    case local
    case online
    case localWithOnlineFallback

    var displayName: String {
        switch self {
        case .local: return "ローカル"
        case .online: return "オンライン"
        case .localWithOnlineFallback: return "ローカル中心（オンライン機能あり）"
        }
    }
}
