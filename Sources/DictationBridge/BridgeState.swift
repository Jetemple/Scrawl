import Foundation

/// The mic's lifecycle as the keyboard sees it. `loading` sits between `idle` and `armed`: the
/// mic is on, but the speech model is warming (a cold load takes ~20 s). A tap here records
/// right away; the words appear once the model is ready. `paused` is a mic that a call, Siri, or
/// another app took: it can't record, and comes back by itself when the interruption ends.
public enum DictationPhase: String, Codable, Sendable {
    case idle
    case loading
    case armed
    case paused
    case capturing
    case transcribing
}

/// What the container app publishes for the keyboard. While the app is not idle it rewrites
/// `heartbeat` every second, so a stale heartbeat means iOS suspended or killed the app.
public struct BridgeState: Codable, Equatable, Sendable {
    public static let heartbeatStaleAfter: TimeInterval = 5
    public static let idle = BridgeState(phase: .idle, heartbeat: .distantPast)

    public var phase: DictationPhase
    public var heartbeat: Date
    public var requestID: UUID?
    public var captureStartedAt: Date?
    public var message: String?

    public init(
        phase: DictationPhase,
        heartbeat: Date,
        requestID: UUID? = nil,
        captureStartedAt: Date? = nil,
        message: String? = nil
    ) {
        self.phase = phase
        self.heartbeat = heartbeat
        self.requestID = requestID
        self.captureStartedAt = captureStartedAt
        self.message = message
    }

    public func isAppResponsive(now: Date = Date()) -> Bool {
        phase != .idle && now.timeIntervalSince(heartbeat) <= Self.heartbeatStaleAfter
    }
}

/// Written by the keyboard right before it posts `startCapture`.
public struct BridgeRequest: Codable, Equatable, Sendable {
    public var id: UUID
    public var issuedAt: Date
    /// The app the keyboard was typing into, when the keyboard's private lookup found it.
    /// Requests written before M2c have no such key and decode as nil.
    public var hostBundleID: String?

    public init(id: UUID = UUID(), issuedAt: Date, hostBundleID: String? = nil) {
        self.id = id
        self.issuedAt = issuedAt
        self.hostBundleID = hostBundleID
    }
}
