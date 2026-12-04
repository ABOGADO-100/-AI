import Foundation

enum AvatarState: Equatable {
    case idle
    case listening
    case thinking
    case speaking

    var displayName: String {
        switch self {
        case .idle: return "待機中"
        case .listening: return "聞いています"
        case .thinking: return "考え中"
        case .speaking: return "話しています"
        }
    }
}

/// A presentation-only expression state. It does not represent human feelings.
enum AvatarMood: Equatable {
    case calm
    case playful
    case curious
    case focused
    case concerned

    var displayName: String {
        switch self {
        case .calm: return "落ち着き中"
        case .playful: return "少し得意げ"
        case .curious: return "好奇心モード"
        case .focused: return "集中中"
        case .concerned: return "気遣いモード"
        }
    }
}
