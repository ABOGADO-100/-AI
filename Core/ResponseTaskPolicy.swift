import Foundation

/// Guards asynchronous assistant output against cancellation and stale sessions.
enum ResponseTaskPolicy {
    static func mayPublish(
        requestID: UUID,
        activeRequestID: UUID?,
        isCancelled: Bool,
        conversationIsCurrent: Bool
    ) -> Bool {
        !isCancelled && activeRequestID == requestID && conversationIsCurrent
    }
}
