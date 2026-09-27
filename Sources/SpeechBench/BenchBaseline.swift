import Foundation

/// Scrawl against what the iPhone already does for free.
public enum BenchBaseline {
    /// WER points by which Parakeet beats Apple's on-device recognizer: 0.05 means Parakeet's
    /// word error rate is 5 points lower, negative means Apple is more accurate. Nil unless both
    /// engines scored the same clips.
    public static func parakeetLead(_ summaries: [EngineSummary]) -> Double? {
        guard let parakeet = summaries.first(where: { $0.engine.hasPrefix("parakeet") }),
              let apple = summaries.first(where: { $0.engine.hasPrefix("apple") }),
              parakeet.samples == apple.samples
        else { return nil }
        return apple.meanWER - parakeet.meanWER
    }
}
