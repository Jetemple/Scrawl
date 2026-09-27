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

    func testPromptsAreTenUniqueNonEmptyEntries() {
        XCTAssertEqual(BenchPrompts.all.count, 10)
        XCTAssertEqual(Set(BenchPrompts.all.map(\.id)).count, 10)
        XCTAssertFalse(BenchPrompts.all.contains { $0.text.isEmpty })
    }
}
