/// Tells whether a recording went silent, judged against its own background noise.
enum TrailingSilence {
    /// Silence added after audio that stops at the last word. The model needs some to finish that word.
    static let paddingSamples = 4800

    /// 60 ms. How long a sound must be over before it is worth transcribing up to there.
    static let pauseSamples = 960

    /// 100 ms. How much more of the ending a second transcript needs before the same words mean anything.
    static let lastWordSamples = 1600

    /// More sound than this after the last word may be a word that was not understood yet.
    static let longestUnexplainedSeconds = 0.2

    private static let frameSamples = 320
    /// Half a second. With less than this the background noise is unknown, and nothing counts as silent.
    private static let minimumBackgroundFrames = 25
    private static let speechToBackgroundRatio: Float = 3
    /// The level `AudioCaptureService` counts as active audio.
    private static let loudestSilence: Float = 0.0075

    static func isSilent(_ recording: [Float], from start: Int) -> Bool {
        guard start <= recording.count, let limit = limit(after: recording[..<start]) else { return false }
        return isSilent(recording[start...], below: limit)
    }

    static func isSilent(_ samples: ArraySlice<Float>, below limit: Float) -> Bool {
        levels(samples).allSatisfy { $0 < limit }
    }

    /// The level that is no longer silence in the room `recording` was made in, or nil if it is too short to tell.
    static func limit(after recording: ArraySlice<Float>) -> Float? {
        let levels = levels(recording).sorted()
        guard levels.count >= minimumBackgroundFrames else { return nil }
        return min(levels[levels.count / 10] * speechToBackgroundRatio, loudestSilence)
    }

    /// Whether the room is so loud that a silence after the last word cannot be told from the noise.
    static func isHiddenByNoise(_ limit: Float) -> Bool {
        limit >= loudestSilence
    }

    /// The loudness of every 20 ms.
    private static func levels(_ samples: ArraySlice<Float>) -> [Float] {
        stride(from: samples.startIndex, to: samples.endIndex, by: frameSamples).map { start in
            let frame = samples[start..<min(start + frameSamples, samples.endIndex)]
            return (frame.reduce(0) { $0 + $1 * $1 } / Float(frame.count)).squareRoot()
        }
    }
}
