import DictationBridge
import XCTest

final class ActivitySnapshotTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 300_000)

    func testArmedKeepsTheDeadlineOnly() {
        let state = BridgeState(phase: .armed, heartbeat: now, captureStartedAt: now)

        let snapshot = ActivitySnapshot(state: state, idleDeadline: now.addingTimeInterval(180), lastText: nil)

        XCTAssertEqual(snapshot, ActivitySnapshot(phase: .armed, idleDeadline: now.addingTimeInterval(180)))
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
