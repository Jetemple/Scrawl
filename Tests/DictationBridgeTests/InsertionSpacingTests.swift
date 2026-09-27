import DictationBridge
import XCTest

final class InsertionSpacingTests: XCTestCase {
    func testNoContextInsertsAsIs() {
        XCTAssertEqual(InsertionSpacing.text("Hello", insertedAfter: nil), "Hello")
        XCTAssertEqual(InsertionSpacing.text("Hello", insertedAfter: ""), "Hello")
    }

    func testWordAfterWordGetsALeadingSpace() {
        XCTAssertEqual(InsertionSpacing.text("there", insertedAfter: "Hi"), " there")
        XCTAssertEqual(InsertionSpacing.text("Next.", insertedAfter: "Done."), " Next.")
    }

    func testExistingWhitespaceIsRespected() {
        XCTAssertEqual(InsertionSpacing.text("there", insertedAfter: "Hi "), "there")
        XCTAssertEqual(InsertionSpacing.text("there", insertedAfter: "Hi\n"), "there")
        XCTAssertEqual(InsertionSpacing.text(" there", insertedAfter: "Hi"), " there")
    }

    func testPunctuationAttachesToThePreviousWord() {
        XCTAssertEqual(InsertionSpacing.text(", then", insertedAfter: "First"), ", then")
        XCTAssertEqual(InsertionSpacing.text("?", insertedAfter: "Ready"), "?")
        XCTAssertEqual(InsertionSpacing.text("\u{2019}s", insertedAfter: "Jack"), "\u{2019}s")
    }

    func testOpeningBracketsAndQuotesTakeNoSpace() {
        XCTAssertEqual(InsertionSpacing.text("note", insertedAfter: "("), "note")
        XCTAssertEqual(InsertionSpacing.text("quote", insertedAfter: "\u{201C}"), "quote")
        XCTAssertEqual(InsertionSpacing.text("path", insertedAfter: "a/"), "path")
    }

    func testEmptyTextStaysEmpty() {
        XCTAssertEqual(InsertionSpacing.text("", insertedAfter: "Hi"), "")
    }
}
