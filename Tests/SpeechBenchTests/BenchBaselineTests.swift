import SpeechBench
import XCTest

final class BenchBaselineTests: XCTestCase {
    private func summary(_ engine: String, samples: Int = 25, wer: Double) -> EngineSummary {
        EngineSummary(engine: engine, samples: samples, meanWER: wer, medianLatencyMS: 300, worstLatencyMS: 900)
    }

    func testPositiveWhenParakeetIsMoreAccurate() throws {
        let lead = try XCTUnwrap(BenchBaseline.parakeetLead([summary("apple-on-device", wer: 0.12), summary("parakeet-v3", wer: 0.05)]))
        XCTAssertEqual(lead, 0.07, accuracy: 1e-9)
    }

    func testNegativeWhenAppleIsMoreAccurate() throws {
        let lead = try XCTUnwrap(BenchBaseline.parakeetLead([summary("apple-on-device", wer: 0.04), summary("parakeet-v3", wer: 0.06)]))
        XCTAssertEqual(lead, -0.02, accuracy: 1e-9)
    }

    func testNilWithoutBothEnginesOnTheSameClips() {
        XCTAssertNil(BenchBaseline.parakeetLead([summary("parakeet-v3", wer: 0.05)]))
        XCTAssertNil(BenchBaseline.parakeetLead([summary("apple-on-device", samples: 20, wer: 0.1), summary("parakeet-v3", wer: 0.05)]))
    }
}
