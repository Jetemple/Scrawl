import Foundation

/// What the keyboard's mic button does and shows, derived from the app's published state.
public enum KeyboardMode: Equatable, Sendable {
    case needsFullAccess
    case needsArm
    case loading
    case ready
    case capturing(startedAt: Date)
    case transcribing

    public static func resolve(hasFullAccess: Bool, state: BridgeState, now: Date = Date()) -> KeyboardMode {
        guard hasFullAccess else { return .needsFullAccess }
        guard state.isAppResponsive(now: now) else { return .needsArm }
        return switch state.phase {
        case .idle, .paused: .needsArm
        case .loading: .loading
        case .armed: .ready
        case .capturing: .capturing(startedAt: state.captureStartedAt ?? state.heartbeat)
        case .transcribing: .transcribing
        }
    }
}
