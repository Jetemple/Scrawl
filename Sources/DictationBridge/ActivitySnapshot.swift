import Foundation

/// What the Live Activity shows, derived from the host's state. It keeps only what a view
/// reads, so a tick that only refreshes the heartbeat maps to an equal snapshot and the app
/// pushes nothing. Clocks tick on the system side from these dates.
public struct ActivitySnapshot: Codable, Hashable, Sendable {
    public static let snippetLimit = 80
    public static let loadingStaleAfter: TimeInterval = 120
    public static let transcribingStaleAfter: TimeInterval = 600

    public var phase: DictationPhase
    /// When an armed or paused mic turns itself off. Nil in every other phase.
    public var idleDeadline: Date?
    /// When the current recording began. Nil unless capturing.
    public var captureStartedAt: Date?
    /// The latest dictation, trimmed and capped at `snippetLimit` characters.
    public var lastText: String?

    public init(
        phase: DictationPhase,
        idleDeadline: Date? = nil,
        captureStartedAt: Date? = nil,
        lastText: String? = nil
    ) {
        self.phase = phase
        self.idleDeadline = idleDeadline
        self.captureStartedAt = captureStartedAt
        self.lastText = lastText
    }

    public init(state: BridgeState, idleDeadline: Date?, lastText: String?) {
        self.init(
            phase: state.phase,
            idleDeadline: state.phase == .armed || state.phase == .paused ? idleDeadline : nil,
            captureStartedAt: state.phase == .capturing ? state.captureStartedAt : nil,
            lastText: lastText.flatMap(Self.snippet)
        )
    }

    /// When iOS should show the activity as stale if Scrawl stops updating it.
    public func staleDate(phaseStartedAt: Date, policy: ArmedSessionPolicy = ArmedSessionPolicy()) -> Date? {
        switch phase {
        case .idle: nil
        case .loading: phaseStartedAt.addingTimeInterval(Self.loadingStaleAfter)
        case .transcribing: phaseStartedAt.addingTimeInterval(Self.transcribingStaleAfter)
        case .armed, .paused: idleDeadline?.addingTimeInterval(10)
        case .capturing: captureStartedAt?.addingTimeInterval(policy.maxCaptureDuration + 30)
        }
    }

    private static func snippet(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count > snippetLimit else { return trimmed }
        return String(trimmed.prefix(snippetLimit - 1)) + "…"
    }
}

/// Remembers when the current phase began without incorporating per-second heartbeats into snapshots.
public struct ActivityPhaseClock {
    private var phase: DictationPhase?
    private var enteredAt: Date?

    public init() {}

    public mutating func startDate(for newPhase: DictationPhase, at now: Date) -> Date {
        guard phase == newPhase, let enteredAt else {
            phase = newPhase
            enteredAt = now
            return now
        }
        return enteredAt
    }
}

/// Deduplicates successfully delivered snapshots while allowing failed starts to retry after a cooldown.
public struct ActivityDeliveryGate {
    public static let retryInterval: TimeInterval = 30

    private var lastPushed: ActivitySnapshot?
    private var lastFailed: ActivitySnapshot?
    private var retryAt: Date?

    public init() {}

    public func shouldPush(_ snapshot: ActivitySnapshot, at now: Date) -> Bool {
        guard snapshot != lastPushed else { return false }
        guard snapshot == lastFailed, let retryAt else { return true }
        return now >= retryAt
    }

    public mutating func markPushed(_ snapshot: ActivitySnapshot) {
        lastPushed = snapshot
        lastFailed = nil
        retryAt = nil
    }

    public mutating func markFailed(_ snapshot: ActivitySnapshot, at now: Date) {
        lastFailed = snapshot
        retryAt = now.addingTimeInterval(Self.retryInterval)
    }

    public mutating func invalidate() {
        lastPushed = nil
        lastFailed = nil
        retryAt = nil
    }
}
