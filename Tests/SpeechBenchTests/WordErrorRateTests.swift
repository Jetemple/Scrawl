import SpeechBench
import XCTest

final class WordErrorRateTests: XCTestCase {
    func testIdenticalTextScoresZero() {
        XCTAssertEqual(WordErrorRate.compute(reference: "Hello, World.", hypothesis: "hello world"), 0)
    }

    func testCurlyApostropheMatchesStraightApostrophe() {
        XCTAssertEqual(WordErrorRate.compute(reference: "I'm late", hypothesis: "I\u{2019}m late"), 0)
    }

    func testOneSubstitutionInFourWords() {
        XCTAssertEqual(
            WordErrorRate.compute(reference: "the cat sat down", hypothesis: "the bat sat down"),
            0.25,
            accuracy: 1e-9
        )
    }

    func testOneDeletionInThreeWords() {
        XCTAssertEqual(
            WordErrorRate.compute(reference: "one two three", hypothesis: "one three"),
            1.0 / 3.0,
            accuracy: 1e-9
        )
    }

    func testOneInsertionInTwoWords() {
        XCTAssertEqual(
            WordErrorRate.compute(reference: "hello world", hypothesis: "hello big world"),
            0.5,
            accuracy: 1e-9
        )
    }

    func testEmptyReference() {
        XCTAssertEqual(WordErrorRate.compute(reference: "", hypothesis: ""), 0)
        XCTAssertEqual(WordErrorRate.compute(reference: "", hypothesis: "noise"), 1)
    }

    func testHyphensSplitWords() {
        XCTAssertEqual(WordErrorRate.normalizedWords("On-device"), ["on", "device"])
    }

    func testFillerWordsNeverCount() {
        XCTAssertEqual(WordErrorRate.compute(reference: "So, um, push it, uh, today.", hypothesis: "So push it today."), 0)
        XCTAssertEqual(WordErrorRate.compute(reference: "So push it today.", hypothesis: "Um, so push it today."), 0)
    }

    func testThousandsSeparatorMatchesBareNumber() {
        XCTAssertEqual(WordErrorRate.compute(reference: "It's $2,400 a month.", hypothesis: "it's 2400 a month"), 0)
        XCTAssertEqual(WordErrorRate.normalizedWords("red, green, 3, 4"), ["red", "green", "3", "4"])
    }

    func testPromptsAreTwentyFiveUniqueNonEmptyEntries() {
        XCTAssertEqual(BenchPrompts.all.count, 25)
        XCTAssertEqual(Set(BenchPrompts.all.map(\.id)).count, 25)
        XCTAssertFalse(BenchPrompts.all.contains { $0.text.isEmpty })
    }

    func testEveryCategoryHasPrompts() {
        for category in BenchCategory.allCases {
            XCTAssertFalse(BenchPrompts.all.filter { $0.category == category }.isEmpty, "\(category) has no prompts")
        }
    }

    /// Recorded clips are named by prompt id, so the original ten must keep their ids and words.
    func testOriginalTenPromptsAreUnchanged() {
        let original = BenchPrompts.all.prefix(10)
        XCTAssertEqual(original.map(\.id), (1...10).map { String(format: "p%02d", $0) })
        XCTAssertEqual(original.first?.text, "Parakeet runs on the Neural Engine, so the phone stays cool while I dictate.")
        XCTAssertEqual(original.last?.text, "Let's move the review to Thursday afternoon if that works for everyone.")
    }
}
