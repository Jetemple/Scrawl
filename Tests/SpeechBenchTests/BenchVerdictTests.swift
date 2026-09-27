import SpeechBench
import XCTest

final class BenchVerdictTests: XCTestCase {
    private func summary(_ engine: String, wer: Double, p50: Int, samples: Int = 10) -> EngineSummary {
        EngineSummary(engine: engine, samples: samples, meanWER: wer, medianLatencyMS: p50, worstLatencyMS: p50 * 2)
    }

    func testWhisperKitWinsAtExactlyThreePointsAndTwiceTheLatency() {
        let summaries = [
            summary("parakeet-v3", wer: 0.13, p50: 400),
            summary("whisperkit/openai_whisper-large-v3", wer: 0.10, p50: 800),
        ]
        XCTAssertEqual(BenchVerdict.decide(summaries), .switchToWhisperKit)
    }

    func testTwoPointsBetterIsNotEnough() {
        let summaries = [
            summary("parakeet-v3", wer: 0.10, p50: 400),
            summary("whisperkit/openai_whisper-large-v3", wer: 0.08, p50: 500),
        ]
        XCTAssertEqual(BenchVerdict.decide(summaries), .keepParakeet)
    }

    func testMoreAccurateButTooSlowKeepsParakeet() {
        let summaries = [
            summary("parakeet-v3", wer: 0.10, p50: 400),
            summary("whisperkit/openai_whisper-large-v3", wer: 0.02, p50: 801),
        ]
        XCTAssertEqual(BenchVerdict.decide(summaries), .keepParakeet)
    }

    func testMissingEngineIsIncomplete() {
        XCTAssertEqual(BenchVerdict.decide([summary("parakeet-v3", wer: 0.1, p50: 400)]), .incomplete)
        XCTAssertEqual(BenchVerdict.decide([]), .incomplete)
    }

    func testDifferentClipCountsAreIncomplete() {
        let summaries = [
            summary("parakeet-v3", wer: 0.20, p50: 400, samples: 10),
            summary("whisperkit/openai_whisper-large-v3", wer: 0.05, p50: 500, samples: 9),
        ]
        XCTAssertEqual(BenchVerdict.decide(summaries), .incomplete)
    }
}
