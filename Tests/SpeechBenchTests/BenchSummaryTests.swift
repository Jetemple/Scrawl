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
        XCTAssertEqual(report.categories, BenchSummary.byCategory(samples))
    }

    func testCategorySummariesFollowCategoryOrderThenEngine() {
        let samples = [
            BenchSample(promptID: "p11", engine: "parakeet", hypothesis: "", wer: 0.4, latencyMS: 1, audioSeconds: 1),
            BenchSample(promptID: "p01", engine: "parakeet", hypothesis: "", wer: 0.2, latencyMS: 1, audioSeconds: 1),
            BenchSample(promptID: "p02", engine: "parakeet", hypothesis: "", wer: 0.0, latencyMS: 1, audioSeconds: 1),
            BenchSample(promptID: "p01", engine: "apple", hypothesis: "", wer: 0.5, latencyMS: 1, audioSeconds: 1),
            BenchSample(promptID: "retired", engine: "parakeet", hypothesis: "", wer: 1, latencyMS: 1, audioSeconds: 1),
        ]

        let categories = BenchSummary.byCategory(samples)

        XCTAssertEqual(categories.map(\.category), [.jargon, .jargon, .messy])
        XCTAssertEqual(categories.map(\.engine), ["apple", "parakeet", "parakeet"])
        XCTAssertEqual(categories[1].samples, 2)
        XCTAssertEqual(categories[1].meanWER, 0.1, accuracy: 1e-9)
        XCTAssertEqual(categories[2].meanWER, 0.4, accuracy: 1e-9)
    }

    /// A results file saved before categories existed still opens, with categories rebuilt.
    func testReportDecodesFileWithoutCategories() throws {
        let json = #"""
        {"createdAt": 0, "summaries": [], "samples": [
          {"promptID": "p08", "engine": "parakeet", "hypothesis": "x", "wer": 0.25, "latencyMS": 300, "audioSeconds": 3}
        ]}
        """#

        let report = try JSONDecoder().decode(BenchReport.self, from: Data(json.utf8))

        XCTAssertEqual(report.summaries.map(\.engine), ["parakeet"])
        XCTAssertEqual(report.categories, [CategorySummary(category: .everyday, engine: "parakeet", samples: 1, meanWER: 0.25)])
    }

    func testReportRoundTripsEngineLoadMS() throws {
        let report = BenchReport(
            createdAt: Date(timeIntervalSince1970: 0),
            samples: [],
            engineLoadMS: ["parakeet-v3": 1200]
        )
        let data = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(BenchReport.self, from: data)
        XCTAssertEqual(decoded.engineLoadMS, ["parakeet-v3": 1200])
    }

    func testOldReportsDecodeWithoutEngineLoadMS() throws {
        let json = #"""
        {"createdAt": 0, "summaries": [], "categories": [], "samples": []}
        """#
        let report = try JSONDecoder().decode(BenchReport.self, from: Data(json.utf8))
        XCTAssertEqual(report.engineLoadMS, [:])
    }
}
