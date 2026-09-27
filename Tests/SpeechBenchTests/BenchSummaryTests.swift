import SpeechBench
import XCTest

final class BenchSummaryTests: XCTestCase {
    private func sample(_ engine: String, wer: Double, latencyMS: Int) -> BenchSample {
        BenchSample(promptID: "p01", engine: engine, hypothesis: "", wer: wer, latencyMS: latencyMS, audioSeconds: 3)
    }

    private var samples: [BenchSample] {
        [
            sample("whisperkit", wer: 0.1, latencyMS: 700),
            sample("parakeet", wer: 0.0, latencyMS: 300),
            sample("whisperkit", wer: 0.2, latencyMS: 1100),
            sample("parakeet", wer: 0.2, latencyMS: 400),
            sample("parakeet", wer: 0.1, latencyMS: 200),
            sample("whisperkit", wer: 0.15, latencyMS: 900),
        ]
    }

    func testSummariesPerEngineSortedByName() throws {
        let summaries = BenchSummary.summarize(samples)

        XCTAssertEqual(summaries.map(\.engine), ["parakeet", "whisperkit"])
        let parakeet = try XCTUnwrap(summaries.first)
        XCTAssertEqual(parakeet.samples, 3)
        XCTAssertEqual(parakeet.meanWER, 0.1, accuracy: 1e-9)
        XCTAssertEqual(parakeet.medianLatencyMS, 300)
        XCTAssertEqual(parakeet.worstLatencyMS, 400)
        let whisper = try XCTUnwrap(summaries.last)
        XCTAssertEqual(whisper.meanWER, 0.15, accuracy: 1e-9)
        XCTAssertEqual(whisper.medianLatencyMS, 900)
        XCTAssertEqual(whisper.worstLatencyMS, 1100)
    }

    func testNoSamplesMeansNoSummaries() {
        XCTAssertEqual(BenchSummary.summarize([]), [])
    }

    func testReportCarriesComputedSummaries() {
        let report = BenchReport(createdAt: Date(timeIntervalSinceReferenceDate: 0), samples: samples)
        XCTAssertEqual(report.summaries, BenchSummary.summarize(samples))
    }
}
