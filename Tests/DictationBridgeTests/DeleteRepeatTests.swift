import DictationBridge
import XCTest

final class DeleteRepeatTests: XCTestCase {
    func testBeforeTheInitialDelayNothingRepeatsYet() {
        let step = DeleteRepeat.step(heldFor: 0.1)
        XCTAssertEqual(step.unit, .character)
        XCTAssertEqual(step.next, DeleteRepeat.initialDelay - 0.1, accuracy: 0.0001)
    }

    func testRightAtTheInitialDelayEntersCharacterRepeat() {
        let step = DeleteRepeat.step(heldFor: DeleteRepeat.initialDelay)
        XCTAssertEqual(step.unit, .character)
        XCTAssertEqual(step.next, DeleteRepeat.characterInterval, accuracy: 0.0001)
    }

    func testStaysOnCharactersUntilWordsAfter() {
        let step = DeleteRepeat.step(heldFor: DeleteRepeat.wordsAfter - 0.01)
        XCTAssertEqual(step.unit, .character)
    }

    func testSwitchesToWordsAtWordsAfter() {
        let step = DeleteRepeat.step(heldFor: DeleteRepeat.wordsAfter)
        XCTAssertEqual(step.unit, .word)
        XCTAssertEqual(step.next, DeleteRepeat.wordInterval, accuracy: 0.0001)
    }

    func testStaysOnWordsAfterThat() {
        let step = DeleteRepeat.step(heldFor: DeleteRepeat.wordsAfter + 5)
        XCTAssertEqual(step.unit, .word)
        XCTAssertEqual(step.next, DeleteRepeat.wordInterval, accuracy: 0.0001)
    }
}
