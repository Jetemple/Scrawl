import DictationBridge
import XCTest

final class ArmedSessionPolicyTests: XCTestCase {
    private let policy = ArmedSessionPolicy()
    private let start = Date(timeIntervalSinceReferenceDate: 20000)

    func testDefaults() {
        XCTAssertEqual(policy.idleTimeout, 180)
        XCTAssertEqual(policy.maxCaptureDuration, 300)
    }

    func testArmedDisarmsAtIdleTimeout() {
        XCTAssertFalse(policy.shouldDisarm(phase: .armed, lastActivity: start, now: start.addingTimeInterval(179)))
        XCTAssertTrue(policy.shouldDisarm(phase: .armed, lastActivity: start, now: start.addingTimeInterval(180)))
    }

    func testAPausedMicIdlesOutLikeAnArmedOne() {
        XCTAssertFalse(policy.shouldDisarm(phase: .paused, lastActivity: start, now: start.addingTimeInterval(179)))
        XCTAssertTrue(policy.shouldDisarm(phase: .paused, lastActivity: start, now: start.addingTimeInterval(180)))
    }

    func testOtherPhasesNeverIdleOut() {
        let late = start.addingTimeInterval(1000)
        XCTAssertFalse(policy.shouldDisarm(phase: .capturing, lastActivity: start, now: late))
        XCTAssertFalse(policy.shouldDisarm(phase: .transcribing, lastActivity: start, now: late))
        XCTAssertFalse(policy.shouldDisarm(phase: .idle, lastActivity: start, now: late))
    }

    func testCaptureIsForceStoppedAtMaxDuration() {
        XCTAssertFalse(policy.shouldForceStop(phase: .capturing, captureStartedAt: start, now: start.addingTimeInterval(299)))
        XCTAssertTrue(policy.shouldForceStop(phase: .capturing, captureStartedAt: start, now: start.addingTimeInterval(300)))
    }

    func testForceStopNeedsACapturingPhaseAndAStartTime() {
        let late = start.addingTimeInterval(1000)
        XCTAssertFalse(policy.shouldForceStop(phase: .armed, captureStartedAt: start, now: late))
        XCTAssertFalse(policy.shouldForceStop(phase: .capturing, captureStartedAt: nil, now: late))
    }

    func testIdleTimeoutTextForOneMinute() {
        let policy = ArmedSessionPolicy(idleTimeout: 60)
        XCTAssertEqual(policy.idleTimeoutText, "1 minute")
    }

    func testIdleTimeoutTextForWholeMinutes() {
        let policy = ArmedSessionPolicy(idleTimeout: 180)
        XCTAssertEqual(policy.idleTimeoutText, "3 minutes")
    }

    func testIdleTimeoutTextForSecondsUnderAMinute() {
        let policy = ArmedSessionPolicy(idleTimeout: 90)
        XCTAssertEqual(policy.idleTimeoutText, "90 seconds")
    }
}
