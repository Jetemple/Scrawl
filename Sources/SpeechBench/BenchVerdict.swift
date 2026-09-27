import Foundation

/// The bake-off decision rule: WhisperKit replaces Parakeet only if its mean WER is at least
/// 3 points lower and its median latency is at most twice Parakeet's.
public enum BenchVerdict: Equatable, Sendable {
    case keepParakeet
    case switchToWhisperKit
    /// One engine is missing, or the engines didn't score the same clips.
    case incomplete

    public static func decide(_ summaries: [EngineSummary]) -> BenchVerdict {
        guard let parakeet = summaries.first(where: { $0.engine.hasPrefix("parakeet") }),
              let whisper = summaries.first(where: { $0.engine.hasPrefix("whisperkit") }),
              parakeet.samples == whisper.samples
        else { return .incomplete }
        // The tolerance keeps 0.13 - 0.10 (0.0299999...) from failing on floating point.
        let accurateEnough = parakeet.meanWER - whisper.meanWER >= 0.03 - 1e-9
        let fastEnough = whisper.medianLatencyMS <= 2 * parakeet.medianLatencyMS
        return accurateEnough && fastEnough ? .switchToWhisperKit : .keepParakeet
    }
}
