import Foundation

public struct BenchSample: Codable, Equatable, Sendable {
    public var promptID: String
    public var engine: String
    public var hypothesis: String
    public var wer: Double
    public var latencyMS: Int
    public var audioSeconds: Double

    public init(promptID: String, engine: String, hypothesis: String, wer: Double, latencyMS: Int, audioSeconds: Double) {
        self.promptID = promptID
        self.engine = engine
        self.hypothesis = hypothesis
        self.wer = wer
        self.latencyMS = latencyMS
        self.audioSeconds = audioSeconds
    }
}

public struct EngineSummary: Codable, Equatable, Sendable {
    public var engine: String
    public var samples: Int
    public var meanWER: Double
    public var medianLatencyMS: Int
    public var worstLatencyMS: Int

    public init(engine: String, samples: Int, meanWER: Double, medianLatencyMS: Int, worstLatencyMS: Int) {
        self.engine = engine
        self.samples = samples
        self.meanWER = meanWER
        self.medianLatencyMS = medianLatencyMS
        self.worstLatencyMS = worstLatencyMS
    }
}

public enum BenchSummary {
    public static func summarize(_ samples: [BenchSample]) -> [EngineSummary] {
        Dictionary(grouping: samples, by: \.engine)
            .map { engine, group in
                let latencies = group.map(\.latencyMS).sorted()
                return EngineSummary(
                    engine: engine,
                    samples: group.count,
                    meanWER: group.map(\.wer).reduce(0, +) / Double(group.count),
                    medianLatencyMS: latencies[latencies.count / 2],
                    worstLatencyMS: latencies[latencies.count - 1]
                )
            }
            .sorted { $0.engine < $1.engine }
    }
}

/// What the app writes to `Documents/bench/results.json`.
public struct BenchReport: Codable, Equatable, Sendable {
    public var createdAt: Date
    public var samples: [BenchSample]
    public var summaries: [EngineSummary]

    public init(createdAt: Date, samples: [BenchSample]) {
        self.createdAt = createdAt
        self.samples = samples
        summaries = BenchSummary.summarize(samples)
    }
}
