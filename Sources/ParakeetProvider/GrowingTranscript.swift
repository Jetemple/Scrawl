import Foundation

/// One piece of a word as Parakeet reports it. Pieces that begin a word start with a space.
struct SpokenToken: Equatable, Sendable {
    let text: String
    let start: Double
    var end: Double?

    var beginsWord: Bool {
        text.hasPrefix(" ")
    }

    var isPunctuation: Bool {
        !text.contains { $0.isLetter || $0.isNumber }
    }
}

/// The transcript of a recording that is still growing. Text before the last pause is settled and
/// never decoded again, so the decode after the recording stops only covers the last few seconds.
struct GrowingTranscript {
    static let sampleRate = 16000

    /// The most audio the model takes in one window. Every pass fills it, because the model spells
    /// words better with more audio around them, and one window costs the same however full it is.
    static let windowSeconds = 15.0
    /// Audio decoded again before the cut when more than one window is waiting.
    static let minimumContextSeconds = 2.0
    /// Speech this close to the end may still change once more audio arrives.
    static let unsettledSeconds = 1.5
    /// Silence this long after the last word settles everything heard so far.
    static let trailingSilenceSeconds = 3.0
    /// Recordings shorter than one window gain nothing, so the first pass waits until one is close to full.
    static let firstPassSeconds = 10.0
    /// New audio needed after a cut, and between two passes, before another pass is worth running.
    static let passAfterCutSeconds = 6.0
    static let passIntervalSeconds = 2.0
    /// Once this much audio is waiting, cut at the widest gap between words even if it is short.
    static let forcedCutSeconds = 10.0
    static let pauseSeconds = 0.5

    private var settled: [SpokenToken] = []
    private(set) var cut = 0.0
    private var lastPassEnd = 0.0

    func tailStart(sampleCount: Int) -> Int {
        let context = Int((cut - Self.minimumContextSeconds) * Double(Self.sampleRate))
        let window = sampleCount - Int(Self.windowSeconds * Double(Self.sampleRate))
        return max(0, min(context, window))
    }

    func isPassDue(sampleCount: Int) -> Bool {
        let end = Self.seconds(sampleCount)
        return end >= Self.firstPassSeconds
            && end - cut >= Self.passAfterCutSeconds
            && end - lastPassEnd >= Self.passIntervalSeconds
    }

    /// Whether the finished recording should be stitched together from the settled text and one last tail.
    /// A recording that fits in one window is decoded whole instead.
    func canFinish(sampleCount: Int) -> Bool {
        let end = Self.seconds(sampleCount)
        return cut > 0 && end > Self.windowSeconds && end >= lastPassEnd
    }

    /// Keeps the words before the last good pause. `tail` is the decode of the audio from `tailStart`.
    mutating func settle(tail: [SpokenToken], sampleCount: Int) {
        let end = Self.seconds(sampleCount)
        lastPassEnd = end
        let limit = end - Self.unsettledSeconds
        let words = unsettledWords(in: tail, sampleCount: sampleCount)
        guard let last = words.last(where: { !$0.isPunctuation }) else {
            cut = max(cut, limit)
            return
        }
        if end - last.start >= Self.trailingSilenceSeconds {
            settled += words
            cut = limit
            return
        }

        var previousStart = cut
        var best: (index: Int, gap: Double)?
        for (index, token) in words.enumerated() where !token.isPunctuation {
            let gap = token.start - previousStart
            if token.beginsWord, token.start < limit, index > 0, gap >= (best?.gap ?? 0) {
                best = (index, gap)
            }
            previousStart = token.start
        }
        guard let best, best.gap >= Self.pauseSeconds || end - cut >= Self.forcedCutSeconds else { return }
        settled += words[..<best.index]
        cut = words[best.index].start - best.gap / 2
    }

    /// When the last word of the recording was over, or nil if that is not known.
    func lastWordEnd(tail: [SpokenToken], sampleCount: Int) -> Double? {
        unsettledWords(in: tail, sampleCount: sampleCount).last { !$0.isPunctuation }?.end
    }

    func text(tail: [SpokenToken], sampleCount: Int) -> String {
        (settled + unsettledWords(in: tail, sampleCount: sampleCount)).map(\.text).joined().trimmingCharacters(in: .whitespaces)
    }

    /// The tail without the words that were settled earlier, with times measured from the start of the recording.
    private func unsettledWords(in tail: [SpokenToken], sampleCount: Int) -> [SpokenToken] {
        let offset = Self.seconds(tailStart(sampleCount: sampleCount))
        let tokens = tail.map { SpokenToken(text: $0.text, start: $0.start + offset, end: $0.end.map { $0 + offset }) }
        guard cut > 0 else { return tokens }
        return Array(tokens.drop { !($0.beginsWord && !$0.isPunctuation && $0.start >= cut) })
    }

    private static func seconds(_ samples: Int) -> Double {
        Double(samples) / Double(sampleRate)
    }
}
