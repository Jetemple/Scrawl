import Foundation

/// Whether the paste target has to be brought forward, and waited for, before ⌘V is sent.
enum PasteFocusDecision: Equatable {
    /// The target already has focus: paste now.
    case pasteNow
    /// Activate the target and give it time to take focus.
    case activateAndWait

    /// - Parameter isDictation: false for a paste chosen from Scrawl's own menu or window, which
    ///   may still be closing even though the target app counts as frontmost.
    static func decide(target: pid_t?, frontmost: pid_t?, isDictation: Bool) -> PasteFocusDecision {
        guard isDictation, let target, target == frontmost else {
            return .activateAndWait
        }
        return .pasteNow
    }
}
