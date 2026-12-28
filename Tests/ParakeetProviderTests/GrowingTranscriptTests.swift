@testable import ParakeetProvider
import XCTest

final class GrowingTranscriptTests: XCTestCase {
    func testKeepsTheWordsBeforeAPauseAndDecodesOnlyTheRest() {
        var transcript = GrowingTranscript()
        transcript.settle(tail: tokens((" One", 1), (" two", 1.3), (" three", 7), (" four", 7.3)), sampleCount: samples(10))
        XCTAssertEqual(transcript.cut, 4.15, accuracy: 0.001)

        // The next decode covers the last 15 s, so it hears the settled words again.
        let tail = tokens((" One", 0), (" two", 0.3), (" three", 6), (" four", 6.3), (" five", 14))
        XCTAssertEqual(transcript.text(tail: tail, sampleCount: samples(16)), "One two three four five")
    }

    func testUsesTheFirstReadingOfSettledWords() {
        var transcript = GrowingTranscript()
        transcript.settle(tail: tokens((" two", 1), (" three", 7), (" four", 7.3)), sampleCount: samples(10))

        let tail = tokens((" too", 0), (" three", 6), (" four", 6.3))
        XCTAssertEqual(transcript.text(tail: tail, sampleCount: samples(16)), "two three four")
    }

    func testDropsPunctuationThatBelongsToTheLastSettledWord() {
        var transcript = GrowingTranscript()
        let first = tokens((" Done", 1), (".", 1.4), (" Next", 7), (" one", 7.3))
        transcript.settle(tail: first, sampleCount: samples(10))
        XCTAssertEqual(transcript.cut, 4, accuracy: 0.001)

        // This time the period lands after the cut.
        let tail = tokens((" Done", 0), (".", 5.5), (" Next", 6), (" one", 6.3))
        XCTAssertEqual(transcript.text(tail: tail, sampleCount: samples(16)), "Done. Next one")
    }

    func testTheLastWordEndsWhereItWasInTheWholeRecording() {
        var transcript = GrowingTranscript()
        let word = SpokenToken(text: " one", start: 1, end: 1.3)
        let stop = SpokenToken(text: ".", start: 1.4, end: 1.5)
        XCTAssertEqual(transcript.lastWordEnd(tail: [word, stop], sampleCount: 2 * 16000), 1.3)
        XCTAssertNil(transcript.lastWordEnd(tail: [], sampleCount: 2 * 16000))

        transcript.settle(
            tail: [SpokenToken(text: " One", start: 1), SpokenToken(text: " two", start: 9), SpokenToken(text: " three", start: 9.2)],
            sampleCount: 11 * 16000
        )
        // The cut is at 5 s, so a tail for 18 s of recording starts at 3 s.
        let last = SpokenToken(text: " four", start: 14, end: 14.5)
        XCTAssertEqual(transcript.lastWordEnd(tail: [last], sampleCount: 18 * 16000), 17.5)
    }

    func testNeverCutsInsideAWord() {
        var transcript = GrowingTranscript()
        transcript.settle(tail: tokens((" Par", 5), ("a", 6), ("keet", 7), (" is", 7.6), (" on", 7.8)), sampleCount: samples(10))

        XCTAssertEqual(transcript.cut, 7.3, accuracy: 0.001)
    }

    func testWaitsForAPauseUntilTheWindowFillsUp() {
        let steady = (0..<40).map { (" w\($0)", Double($0) * 0.3) }
        var early = GrowingTranscript()
        early.settle(tail: tokens(steady.filter { $0.1 < 9.5 }), sampleCount: samples(9.5))
        XCTAssertEqual(early.cut, 0)

        var late = GrowingTranscript()
        late.settle(tail: tokens(steady), sampleCount: samples(12))
        XCTAssertGreaterThan(late.cut, 0)
    }

    func testLeavesTheNewestSpeechOpen() {
        var transcript = GrowingTranscript()
        transcript.settle(tail: tokens((" One", 1), (" two", 1.3), (" maybe", 9)), sampleCount: samples(9.8))

        XCTAssertLessThan(transcript.cut, 1.3)
    }

    func testLongSilenceSettlesEverythingHeard() {
        var transcript = GrowingTranscript()
        transcript.settle(tail: tokens((" All", 1), (" done", 1.3), (".", 1.5)), sampleCount: samples(12))
        XCTAssertEqual(transcript.cut, 10.5, accuracy: 0.001)
        transcript.settle(tail: [], sampleCount: samples(30))
        XCTAssertEqual(transcript.cut, 28.5, accuracy: 0.001)

        XCTAssertEqual(transcript.text(tail: [], sampleCount: samples(31)), "All done.")
    }

    func testEveryTailFitsInOneWindowAndKeepsContext() {
        var transcript = GrowingTranscript()
        XCTAssertEqual(transcript.tailStart(sampleCount: samples(12)), 0)
        transcript.settle(tail: tokens((" One", 1), (" two", 21), (" three", 21.3)), sampleCount: samples(24))
        XCTAssertEqual(transcript.cut, 11, accuracy: 0.001)

        XCTAssertEqual(transcript.tailStart(sampleCount: samples(24)), samples(9))
        // Falling behind keeps two seconds of context, even if that takes more than one window.
        XCTAssertEqual(transcript.tailStart(sampleCount: samples(60)), samples(9))
    }

    func testShortRecordingsAreLeftAlone() {
        var transcript = GrowingTranscript()
        XCTAssertFalse(transcript.isPassDue(sampleCount: samples(9.9)))
        XCTAssertTrue(transcript.isPassDue(sampleCount: samples(10)))

        transcript.settle(tail: tokens((" One", 1), (" two", 7), (" three", 7.3)), sampleCount: samples(10))
        XCTAssertFalse(transcript.isPassDue(sampleCount: samples(11.5)))
        XCTAssertFalse(transcript.canFinish(sampleCount: samples(14)))
        XCTAssertTrue(transcript.canFinish(sampleCount: samples(16)))
    }

    func testDoesNotFinishARecordingItSettledNothingOf() {
        XCTAssertFalse(GrowingTranscript().canFinish(sampleCount: samples(60)))
    }

    private func tokens(_ words: (String, Double)...) -> [SpokenToken] {
        tokens(words)
    }

    private func tokens(_ words: [(String, Double)]) -> [SpokenToken] {
        words.map { SpokenToken(text: $0.0, start: $0.1) }
    }

    private func samples(_ seconds: Double) -> Int {
        Int(seconds * Double(GrowingTranscript.sampleRate))
    }
}
