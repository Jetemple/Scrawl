import Foundation

/// Bounds how long the hot mic stays on. An armed or paused mic with no dictation disarms after
/// `idleTimeout`; a capture nobody stopped is force-stopped after `maxCaptureDuration`.
public struct ArmedSessionPolicy: Equatable, Sendable {
    public var idleTimeout: TimeInterval
    public var maxCaptureDuration: TimeInterval

    public init(idleTimeout: TimeInterval = 180, maxCaptureDuration: TimeInterval = 300) {
        self.idleTimeout = idleTimeout
        self.maxCaptureDuration = maxCaptureDuration
    }

    /// A human phrase for `idleTimeout`: "90 seconds" below a minute, otherwise "N minute(s)".
    public var idleTimeoutText: String {
        guard idleTimeout >= 60, idleTimeout.truncatingRemainder(dividingBy: 60) == 0 else {
            return "\(Int(idleTimeout)) seconds"
        }
        let minutes = Int(idleTimeout / 60)
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    public func shouldDisarm(phase: DictationPhase, lastActivity: Date, now: Date) -> Bool {
        (phase == .armed || phase == .paused) && now.timeIntervalSince(lastActivity) >= idleTimeout
    }

    public func shouldForceStop(phase: DictationPhase, captureStartedAt: Date?, now: Date) -> Bool {
        guard phase == .capturing, let captureStartedAt else { return false }
        return now.timeIntervalSince(captureStartedAt) >= maxCaptureDuration
    }
}
