import DictationBridge
import XCTest

final class BridgeStateTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 10000)

    func testHeartbeatExactlyFiveSecondsOldIsResponsive() {
        let state = BridgeState(phase: .armed, heartbeat: now.addingTimeInterval(-5.0))
        XCTAssertTrue(state.isAppResponsive(now: now))
    }

    func testHeartbeatOlderThanFiveSecondsIsStale() {
        let state = BridgeState(phase: .armed, heartbeat: now.addingTimeInterval(-5.1))
        XCTAssertFalse(state.isAppResponsive(now: now))
    }

    func testIdleIsNeverResponsive() {
        let state = BridgeState(phase: .idle, heartbeat: now)
        XCTAssertFalse(state.isAppResponsive(now: now))
    }

    func testIdleConstantHasNoRequest() {
        XCTAssertEqual(BridgeState.idle.phase, .idle)
        XCTAssertNil(BridgeState.idle.requestID)
        XCTAssertEqual(BridgeState.idle.heartbeat, .distantPast)
    }
}
