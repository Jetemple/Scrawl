import DictationBridge
import XCTest

final class ActivitySnapshotTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 300_000)

    func testArmedKeepsTheDeadlineOnly() {
        let state = BridgeState(phase: .armed, heartbeat: now, captureStartedAt: now)

        let snapshot = ActivitySnapshot(state: state, idleDeadline: now.addingTimeInterval(180), lastText: nil)

        XCTAssertEqual(snapshot, ActivitySnapshot(phase: .armed, idleDeadline: now.addingTimeInterval(180)))
    }

    /// A paused mic keeps its deadline so the activity goes stale if iOS never wakes Scrawl.
    func testPausedKeepsTheDeadlineAndGoesStaleRightAfterIt() {
        let state = BridgeState(phase: .paused, heartbeat: now, captureStartedAt: now)
        let deadline = now.addingTimeInterval(180)

        let snapshot = ActivitySnapshot(state: state, idleDeadline: deadline, lastText: nil)

        XCTAssertEqual(snapshot, ActivitySnapshot(phase: .paused, idleDeadline: deadline))
        XCTAssertEqual(snapshot.staleDate(phaseStartedAt: now), deadline.addingTimeInterval(10))
    }

    func testCapturingKeepsTheStartOnly() {
        let state = BridgeState(phase: .capturing, heartbeat: now, captureStartedAt: now)

        let snapshot = ActivitySnapshot(state: state, idleDeadline: now.addingTimeInterval(180), lastText: nil)

        XCTAssertEqual(snapshot, ActivitySnapshot(phase: .capturing, captureStartedAt: now))
    }

    func testLoadingAndTranscribingCarryNoClock() {
        for phase in [DictationPhase.loading, .transcribing] {
            let state = BridgeState(phase: phase, heartbeat: now, captureStartedAt: now)

            let snapshot = ActivitySnapshot(state: state, idleDeadline: now, lastText: nil)

            XCTAssertEqual(snapshot, ActivitySnapshot(phase: phase))
        }
    }

    /// The app ticks every second; a tick that only moves the heartbeat must not cost an update.
    func testAHeartbeatOnlyChangeGivesAnEqualSnapshot() {
        let deadline = now.addingTimeInterval(180)
        let first = ActivitySnapshot(state: BridgeState(phase: .armed, heartbeat: now), idleDeadline: deadline, lastText: "hi")
        let second = ActivitySnapshot(
            state: BridgeState(phase: .armed, heartbeat: now.addingTimeInterval(1)), idleDeadline: deadline, lastText: "hi"
        )

        XCTAssertEqual(first, second)
    }

    func testLoadingAndTranscribingBecomeStaleAfterBoundedPhaseDurations() {
        let loading = ActivitySnapshot(phase: .loading)
        let transcribing = ActivitySnapshot(phase: .transcribing)

        XCTAssertEqual(loading.staleDate(phaseStartedAt: now), now.addingTimeInterval(120))
        XCTAssertEqual(transcribing.staleDate(phaseStartedAt: now), now.addingTimeInterval(600))
        XCTAssertNil(ActivitySnapshot(phase: .idle).staleDate(phaseStartedAt: now))
    }

    func testPhaseClockDoesNotMoveOnHeartbeatAndResetsOnTransition() {
        var clock = ActivityPhaseClock()

        XCTAssertEqual(clock.startDate(for: .loading, at: now), now)
        XCTAssertEqual(clock.startDate(for: .loading, at: now.addingTimeInterval(1)), now)
        XCTAssertEqual(clock.startDate(for: .transcribing, at: now.addingTimeInterval(2)), now.addingTimeInterval(2))
    }

    func testDeliveryGateDedupesSuccessAndRetriesFailureAfterBackoff() {
        var gate = ActivityDeliveryGate()
        let snapshot = ActivitySnapshot(phase: .loading)
        gate.markPushed(snapshot)

        XCTAssertFalse(gate.shouldPush(snapshot, at: now))

        let failed = ActivitySnapshot(phase: .transcribing)
        gate.markFailed(failed, at: now)

        XCTAssertFalse(gate.shouldPush(failed, at: now.addingTimeInterval(29)))
        XCTAssertTrue(gate.shouldPush(failed, at: now.addingTimeInterval(30)))
        XCTAssertTrue(gate.shouldPush(ActivitySnapshot(phase: .armed), at: now))
    }

    func testLastTextIsTrimmedAndCapped() {
        let state = BridgeState(phase: .armed, heartbeat: now)

        XCTAssertEqual(ActivitySnapshot(state: state, idleDeadline: nil, lastText: "  hi there \n").lastText, "hi there")
        XCTAssertNil(ActivitySnapshot(state: state, idleDeadline: nil, lastText: " \n ").lastText)
        let exact = String(repeating: "a", count: 80)
        XCTAssertEqual(ActivitySnapshot(state: state, idleDeadline: nil, lastText: exact).lastText, exact)
        let long = String(repeating: "a", count: 100)
        XCTAssertEqual(
            ActivitySnapshot(state: state, idleDeadline: nil, lastText: long).lastText,
            String(repeating: "a", count: 79) + "…"
        )
    }
}
