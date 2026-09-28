import ActivityKit
import DictationBridge
import Foundation

/// Mirrors the mic into one Live Activity: started when the mic turns on, updated when the
/// snapshot changes, ended when the mic turns off. Clocks tick on the system side, so a
/// steady armed mic costs no updates at all.
@MainActor
final class LiveActivityController {
    private let log: DiagnosticsLog
    private var activity: Activity<ScrawlActivityAttributes>?
    private var lastPushed: ActivitySnapshot?

    init(log: DiagnosticsLog) {
        self.log = log
    }

    /// A previous run that iOS killed can leave its activity on screen. Called once per launch,
    /// before this run starts its own.
    func endLeftovers() {
        let leftovers = Activity<ScrawlActivityAttributes>.activities
        guard !leftovers.isEmpty else { return }
        log.record("liveActivityLeftovers", ["count": leftovers.count])
        for leftover in leftovers {
            Task { await leftover.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Clears the dedupe memory so the next `sync` pushes an update even when the snapshot is
    /// unchanged. Display settings live in the App Group and are read by the widget at render
    /// time, so a toggle change needs a push to reach the screen.
    func invalidateDedupe() {
        lastPushed = nil
    }

    func sync(_ snapshot: ActivitySnapshot, isEnabled: Bool) {
        guard isEnabled else {
            // A disable mid-arm must also clear the dedupe memory, or re-enabling would see an
            // equal snapshot and never restart the activity.
            lastPushed = nil
            end()
            return
        }
        guard snapshot != lastPushed else { return }
        // Recorded even if the request below fails, so a refused start isn't retried every second.
        lastPushed = snapshot
        guard snapshot.phase != .idle else {
            end()
            return
        }
        let content = ActivityContent(state: snapshot, staleDate: Self.staleDate(for: snapshot))
        if let activity {
            Task { await activity.update(content) }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            log.record("liveActivityFailed", ["error": "disabledInSettings"])
            return
        }
        do {
            activity = try Activity.request(attributes: ScrawlActivityAttributes(), content: content, pushType: nil)
            log.record("liveActivityStarted", ["phase": snapshot.phase.rawValue])
        } catch {
            log.record("liveActivityFailed", ["error": String(describing: error)])
        }
    }

    /// For `willTerminate`: waits up to a second so the activity leaves with the process
    /// instead of sitting in the Dynamic Island until the next launch clears it.
    func endBeforeExit() {
        guard let activity else { return }
        self.activity = nil
        lastPushed = nil
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            await activity.end(nil, dismissalPolicy: .immediate)
            done.signal()
        }
        _ = done.wait(timeout: .now() + 1)
    }

    private func end() {
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
        log.record("liveActivityEnded")
    }

    /// Past this date the view reads "Scrawl stopped". The app always updates or ends the
    /// activity before then, so reaching it means iOS killed Scrawl.
    private static func staleDate(for snapshot: ActivitySnapshot) -> Date? {
        switch snapshot.phase {
        case .armed: snapshot.idleDeadline?.addingTimeInterval(10)
        case .capturing: snapshot.captureStartedAt?.addingTimeInterval(ArmedSessionPolicy().maxCaptureDuration + 30)
        case .idle, .loading, .transcribing: nil
        }
    }
}
