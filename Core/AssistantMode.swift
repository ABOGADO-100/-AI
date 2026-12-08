import Foundation

enum AssistantMode: Equatable {
    case local
    case online
    case localWithOnlineFallback

    var displayName: String {
        switch self {
        case .local: return "ローカル"
        case .online: return "オンライン"
        case .localWithOnlineFallback: return "ローカル優先（検索時のみ通信）"
        }
    }
}
