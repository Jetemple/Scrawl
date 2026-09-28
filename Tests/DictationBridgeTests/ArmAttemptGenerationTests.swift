import DictationBridge
import XCTest

final class ArmAttemptGenerationTests: XCTestCase {
    func testInvalidationPreventsASuspendedArmAttemptFromContinuing() {
        var generation = ArmAttemptGeneration()
        let suspendedAttempt = generation.current

        XCTAssertTrue(generation.isCurrent(suspendedAttempt))
        generation.invalidate()

        XCTAssertFalse(generation.isCurrent(suspendedAttempt))
        XCTAssertTrue(generation.isCurrent(generation.current))
    }
}
