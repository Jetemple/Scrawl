import XCTest
@testable import WritingStyle

final class WritingStyleFormatterTests: XCTestCase {
    func testFormalIsNoOp() {
        let result = WritingStyleFormatter.apply(style: .formal, to: "Hello world.")
        XCTAssertEqual(result, "Hello world.")
    }

    func testCasualDropsTrailingPeriod() {
        let result = WritingStyleFormatter.apply(style: .casual, to: "Hello world.")
        XCTAssertEqual(result, "Hello world")
    }

    func testCasualLeavesQuestionAndExclamationAlone() {
        let result = WritingStyleFormatter.apply(style: .casual, to: "Wait, really? That's great!")
        XCTAssertEqual(result, "Wait, really? That's great!")
    }

    func testCasualPreservesDecimalPeriod() {
        let result = WritingStyleFormatter.apply(style: .casual, to: "Call me at 3.5pm.")
        XCTAssertEqual(result, "Call me at 3.5pm")
    }

    func testCasualPreservesEllipsis() {
        let result = WritingStyleFormatter.apply(style: .casual, to: "Wait...")
        XCTAssertEqual(result, "Wait...")
    }

    func testCasualBailsOutPastTenSentences() {
        let sentence = "This is a sentence."
        let elevenSentences = Array(repeating: sentence, count: 11).joined(separator: " ")
        let result = WritingStyleFormatter.apply(style: .casual, to: elevenSentences)
        XCTAssertEqual(result, elevenSentences)
    }

    func testVeryCasualHasNoSentenceLimit() {
        let sentence = "This is a sentence."
        let elevenSentences = Array(repeating: sentence, count: 11).joined(separator: " ")
        let result = WritingStyleFormatter.apply(style: .veryCasual, to: elevenSentences)
        let expectedSentence = "This is a sentence"
        let expected = Array(repeating: expectedSentence, count: 11).joined(separator: " ")
        XCTAssertEqual(result, expected)
    }

    func testCasualDropsEveryTerminalPeriodNotJustTheLast() {
        let result = WritingStyleFormatter.apply(style: .casual, to: "One. Two. Three.")
        XCTAssertEqual(result, "One Two Three")
    }
}
