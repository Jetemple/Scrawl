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

    /// Mean WER per category and engine, in `BenchCategory` order. Samples whose prompt is no
    /// longer in `BenchPrompts` are skipped.
    public static func byCategory(_ samples: [BenchSample]) -> [CategorySummary] {
        let categories = Dictionary(uniqueKeysWithValues: BenchPrompts.all.map { ($0.id, $0.category) })
        var groups: [CategoryKey: [Double]] = [:]
        for sample in samples {
            guard let category = categories[sample.promptID] else { continue }
            groups[CategoryKey(category: category, engine: sample.engine), default: []].append(sample.wer)
        }
        let order = BenchCategory.allCases
        return groups
            .map { key, wers in
                CategorySummary(
                    category: key.category,
                    engine: key.engine,
                    samples: wers.count,
                    meanWER: wers.reduce(0, +) / Double(wers.count)
                )
            }
            .sorted {
                (order.firstIndex(of: $0.category) ?? 0, $0.engine) < (order.firstIndex(of: $1.category) ?? 0, $1.engine)
            }
    }

    private struct CategoryKey: Hashable {
        var category: BenchCategory
        var engine: String
    }
}

public struct CategorySummary: Codable, Equatable, Sendable {
    public var category: BenchCategory
    public var engine: String
    public var samples: Int
    public var meanWER: Double

    public init(category: BenchCategory, engine: String, samples: Int, meanWER: Double) {
        self.category = category
        self.engine = engine
        self.samples = samples
        self.meanWER = meanWER
    }
}

/// What the app writes to `Documents/bench/results.json`.
public struct BenchReport: Codable, Equatable, Sendable {
    public var createdAt: Date
    public var samples: [BenchSample]
    public var summaries: [EngineSummary]
    public var categories: [CategorySummary]
    /// Milliseconds to a loaded provider per engine.
    public var engineLoadMS: [String: Int]

    public init(createdAt: Date, samples: [BenchSample], engineLoadMS: [String: Int] = [:]) {
        self.createdAt = createdAt
        self.samples = samples
        summaries = BenchSummary.summarize(samples)
        categories = BenchSummary.byCategory(samples)
        self.engineLoadMS = engineLoadMS
    }

    /// Rebuilds the summaries from the samples, so a results file written before a summary
    /// field existed still loads.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            createdAt: container.decode(Date.self, forKey: .createdAt),
            samples: container.decode([BenchSample].self, forKey: .samples)
        )
        engineLoadMS = try container.decodeIfPresent([String: Int].self, forKey: .engineLoadMS) ?? [:]
    }
}
