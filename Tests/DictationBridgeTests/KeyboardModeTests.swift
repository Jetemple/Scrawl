import DictationBridge
import XCTest

final class KeyboardModeTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 30000)

    private func state(_ phase: DictationPhase, age: TimeInterval = 1, captureStartedAt: Date? = nil) -> BridgeState {
        BridgeState(phase: phase, heartbeat: now.addingTimeInterval(-age), captureStartedAt: captureStartedAt)
    }

    func testFullAccessComesFirst() {
        XCTAssertEqual(KeyboardMode.resolve(hasFullAccess: false, state: state(.armed), now: now), .needsFullAccess)
    }

    func testStaleOrIdleAppNeedsArming() {
        XCTAssertEqual(KeyboardMode.resolve(hasFullAccess: true, state: state(.armed, age: 6), now: now), .needsArm)
        XCTAssertEqual(KeyboardMode.resolve(hasFullAccess: true, state: state(.idle), now: now), .needsArm)
        XCTAssertEqual(KeyboardMode.resolve(hasFullAccess: true, state: .idle, now: now), .needsArm)
    }

    func testArmedAppIsReady() {
        XCTAssertEqual(KeyboardMode.resolve(hasFullAccess: true, state: state(.armed), now: now), .ready)
    }

    func testCapturingCarriesTheCaptureStart() {
        let started = now.addingTimeInterval(-4)
        XCTAssertEqual(
            KeyboardMode.resolve(hasFullAccess: true, state: state(.capturing, captureStartedAt: started), now: now),
            .capturing(startedAt: started)
        )
    }

    func testCapturingWithoutAStartFallsBackToTheHeartbeat() {
        let capturing = state(.capturing, age: 2)
        XCTAssertEqual(
            KeyboardMode.resolve(hasFullAccess: true, state: capturing, now: now),
            .capturing(startedAt: capturing.heartbeat)
        )
    }

    func testTranscribing() {
        XCTAssertEqual(KeyboardMode.resolve(hasFullAccess: true, state: state(.transcribing), now: now), .transcribing)
    }

    func testLoadingIsReadyToRecordOnceTheAppAnswers() {
        XCTAssertEqual(KeyboardMode.resolve(hasFullAccess: true, state: state(.loading), now: now), .loading)
    }

    /// A paused mic can't record, so the key offers to turn it on, same as an idle one.
    func testAPausedMicNeedsArming() {
        XCTAssertEqual(KeyboardMode.resolve(hasFullAccess: true, state: state(.paused), now: now), .needsArm)
    }

    func testStaleLoadingNeedsArming() {
        XCTAssertEqual(KeyboardMode.resolve(hasFullAccess: true, state: state(.loading, age: 6), now: now), .needsArm)
    }
}
