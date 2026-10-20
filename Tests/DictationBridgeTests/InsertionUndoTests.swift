import DictationBridge
import XCTest

final class InsertionUndoTests: XCTestCase {
    func testADictationRightBeforeTheCursorIsDeletedWhole() {
        XCTAssertEqual(InsertionUndo.count(for: " hello there.", before: "Notes: hello there."), 13)
    }

    func testAFieldHoldingOnlyTheDictationIsDeletedWhole() {
        XCTAssertEqual(InsertionUndo.count(for: "hello there.", before: "hello there."), 12)
    }

    func testCountsCharactersTheWayDeleteBackwardDoes() {
        // One delete removes a whole emoji or accented letter, however many bytes it takes.
        XCTAssertEqual(InsertionUndo.count(for: "café 👍🏽", before: "café 👍🏽"), 6)
    }

    func testAnAccentTheAppSpellsDifferentlyStillMatches() {
        // "é" as one code point in the dictation, as "e" plus a combining accent in the field.
        XCTAssertEqual(InsertionUndo.count(for: " café", before: "Un cafe\u{301}"), 5)
    }

    func testNothingIsDeletedWhenTheFieldSplitsTheDictationsFirstCharacter() {
        // The field's "🇺" and the dictation's "🇸" join into one flag, so the dictation's first
        // character isn't in the field on its own anymore.
        XCTAssertNil(InsertionUndo.count(for: "🇸 ok", before: "🇺🇸 ok"))
    }

    func testNothingIsDeletedOnceSomethingElseFollowsTheDictation() {
        XCTAssertNil(InsertionUndo.count(for: "hello there.", before: "hello there. "))
        XCTAssertNil(InsertionUndo.count(for: "hello there.", before: "hello there"))
    }

    func testNothingIsDeletedWhenTheCursorIsSomewhereElse() {
        XCTAssertNil(InsertionUndo.count(for: "hello there.", before: "Dear Sam,"))
    }

    func testNothingIsDeletedWhenTheFieldShowsNoText() {
        XCTAssertNil(InsertionUndo.count(for: "hello there.", before: nil))
        XCTAssertNil(InsertionUndo.count(for: "hello there.", before: ""))
    }

    /// Apps often report only the last sentence before the cursor. That ending can't tell a long
    /// dictation apart from one Jack edited, and deleting the whole dictation's length on its say-so
    /// can take out text before it.
    func testNothingIsDeletedWhenTheFieldShowsOnlyTheEndOfTheDictation() {
        XCTAssertNil(InsertionUndo.count(for: "First sentence. Second sentence.", before: " Second sentence."))
    }

    func testNothingIsDeletedWhenTheDictationWasEditedDownToAMatchingEnding() {
        // "First sentence. Second" was deleted by hand; "Dear Sam," must survive.
        XCTAssertNil(InsertionUndo.count(for: "First sentence. Second sentence.", before: "sentence."))
        XCTAssertNil(InsertionUndo.count(for: " First sentence. Second sentence.", before: "Dear Sam, sentence."))
    }

    func testNothingIsDeletedWhenTheDictationWasEditedInTheMiddle() {
        XCTAssertNil(InsertionUndo.count(for: "hello there.", before: "hello where."))
    }

    func testAnEmptyDictationIsNeverDeleted() {
        XCTAssertNil(InsertionUndo.count(for: "", before: "hello"))
    }
}
