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
        let expected = Array(repeating: sentence, count: 10).joined(separator: " ") + " This is a sentence"
        XCTAssertEqual(result, expected)
    }

    func testCasualKeepsInteriorPeriodsAndDropsOnlyTheLast() {
        let result = WritingStyleFormatter.apply(style: .casual, to: "One. Two. Three.")
        XCTAssertEqual(result, "One. Two. Three")
    }

    func testCasualKeepsInteriorBoundariesInRealDictation() {
        let result = WritingStyleFormatter.apply(style: .casual, to: "This is a test. How's it going?")
        XCTAssertEqual(result, "This is a test. How's it going?")
    }

    func testCasualDropsTrailingPeriodAfterANumber() {
        let result = WritingStyleFormatter.apply(style: .casual, to: "Read chapter 5.")
        XCTAssertEqual(result, "Read chapter 5")
    }

    func testCasualDropsTrailingPeriodBeforeTrailingWhitespace() {
        let result = WritingStyleFormatter.apply(style: .casual, to: "Message. ")
        XCTAssertEqual(result, "Message ")
    }

    func testVeryCasualDropsTrailingPeriodBeforeTrailingNewline() {
        let result = WritingStyleFormatter.apply(style: .veryCasual, to: "Message.\n")
        XCTAssertEqual(result, "Message\n")
    }

    func testCasualCapCountsQuestionsAndExclamations() {
        let questions = Array(repeating: "Really?", count: 5).joined(separator: " ")
        let exclamations = Array(repeating: "Great!", count: 5).joined(separator: " ")
        let elevenSentences = questions + " " + exclamations + " Done."
        let result = WritingStyleFormatter.apply(style: .casual, to: elevenSentences)
        XCTAssertEqual(result, elevenSentences)
    }

    func testCasualCapCountsPeriodsAfterNumbers() {
        let sentence = "Read chapter 5."
        let elevenSentences = Array(repeating: sentence, count: 11).joined(separator: " ")
        let result = WritingStyleFormatter.apply(style: .casual, to: elevenSentences)
        XCTAssertEqual(result, elevenSentences)
    }
}
