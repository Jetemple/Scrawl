import Foundation

/// Bounds how long the hot mic stays on. An armed mic with no dictation disarms after
/// `idleTimeout`; a capture nobody stopped is force-stopped after `maxCaptureDuration`.
public struct ArmedSessionPolicy: Equatable, Sendable {
    public var idleTimeout: TimeInterval
    public var maxCaptureDuration: TimeInterval

    public init(idleTimeout: TimeInterval = 180, maxCaptureDuration: TimeInterval = 300) {
        self.idleTimeout = idleTimeout
        self.maxCaptureDuration = maxCaptureDuration
    }

    public func shouldDisarm(phase: DictationPhase, lastActivity: Date, now: Date) -> Bool {
        phase == .armed && now.timeIntervalSince(lastActivity) >= idleTimeout
    }

    public func shouldForceStop(phase: DictationPhase, captureStartedAt: Date?, now: Date) -> Bool {
        guard phase == .capturing, let captureStartedAt else { return false }
        return now.timeIntervalSince(captureStartedAt) >= maxCaptureDuration
    }
}
