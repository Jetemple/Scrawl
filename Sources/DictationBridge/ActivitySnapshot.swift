import Foundation

/// What the Live Activity shows, derived from the host's state. It keeps only what a view
/// reads, so a tick that only refreshes the heartbeat maps to an equal snapshot and the app
/// pushes nothing. Clocks tick on the system side from these dates.
public struct ActivitySnapshot: Codable, Hashable, Sendable {
    public static let snippetLimit = 80

    public var phase: DictationPhase
    /// When an armed mic turns itself off. Nil in every other phase.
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
            idleDeadline: state.phase == .armed ? idleDeadline : nil,
            captureStartedAt: state.phase == .capturing ? state.captureStartedAt : nil,
            lastText: lastText.flatMap(Self.snippet)
        )
    }

    private static func snippet(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count > snippetLimit else { return trimmed }
        return String(trimmed.prefix(snippetLimit - 1)) + "…"
    }
}
