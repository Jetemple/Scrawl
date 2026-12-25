@testable import AppUI
import XCTest

final class PasteFocusDecisionTests: XCTestCase {
    func testDictationPastesAtOnceWhenTheTargetStillHasFocus() {
        XCTAssertEqual(PasteFocusDecision.decide(target: 42, frontmost: 42, isDictation: true), .pasteNow)
    }

    func testSwitchingAppsWhileTranscribingBringsTheTargetBack() {
        XCTAssertEqual(PasteFocusDecision.decide(target: 42, frontmost: 7, isDictation: true), .activateAndWait)
    }

    func testUnknownTargetOrFrontmostAppWaits() {
        XCTAssertEqual(PasteFocusDecision.decide(target: nil, frontmost: nil, isDictation: true), .activateAndWait)
        XCTAssertEqual(PasteFocusDecision.decide(target: 42, frontmost: nil, isDictation: true), .activateAndWait)
    }

    /// Scrawl's own menu may still be closing even though the target counts as frontmost.
    func testPasteFromTheMenuAlwaysWaits() {
        XCTAssertEqual(PasteFocusDecision.decide(target: 42, frontmost: 42, isDictation: false), .activateAndWait)
    }
}
