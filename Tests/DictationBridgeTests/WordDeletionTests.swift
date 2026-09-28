import DictationBridge
import XCTest

final class WordDeletionTests: XCTestCase {
    func testDeletesTheLastWordAndItsTrailingSpace() {
        XCTAssertEqual(WordDeletion.count(before: "hello world"), 5)
        XCTAssertEqual(WordDeletion.count(before: "hello world "), 6)
    }

    func testTrailingPunctuationAndSpacesCountWithTheWord() {
        XCTAssertEqual(WordDeletion.count(before: "hello world.  "), 8)
    }

    func testASingleWordDeletesTheWholeWord() {
        XCTAssertEqual(WordDeletion.count(before: "hello"), 5)
    }

    func testEmptyOrNilDeletesOneCharacter() {
        XCTAssertEqual(WordDeletion.count(before: ""), 1)
        XCTAssertEqual(WordDeletion.count(before: nil), 1)
    }

    func testATrailingNewlineDeletesOneCharacter() {
        XCTAssertEqual(WordDeletion.count(before: "line one\n"), 1)
    }

    func testANewlineStopsTheWordScan() {
        XCTAssertEqual(WordDeletion.count(before: "one\ntwo"), 3)
    }

    func testAllWhitespaceDeletesAllOfIt() {
        XCTAssertEqual(WordDeletion.count(before: "   "), 3)
    }

    func testCountsCharactersNotUnicodeScalars() {
        XCTAssertEqual(WordDeletion.count(before: "ok 👍🏽 "), 2)
    }
}
