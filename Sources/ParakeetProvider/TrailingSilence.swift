/// Tells whether a recording went silent, judged against its own background noise.
enum TrailingSilence {
    /// Silence added after audio that stops at the last word. The model needs some to finish that word.
    static let paddingSamples = 4800

    private static let frameSamples = 320
    /// Half a second. With less than this the background noise is unknown, and nothing counts as silent.
    private static let minimumBackgroundFrames = 25
    private static let speechToBackgroundRatio: Float = 3
    /// The level `AudioCaptureService` counts as active audio.
    private static let loudestSilence: Float = 0.0075

    static func isSilent(_ recording: [Float], from start: Int) -> Bool {
        guard start <= recording.count else { return false }
        let before = levels(recording[..<start]).sorted()
        guard before.count >= minimumBackgroundFrames else { return false }
        let limit = min(before[before.count / 10] * speechToBackgroundRatio, loudestSilence)
        return levels(recording[start...]).allSatisfy { $0 < limit }
    }

    /// The loudness of every 20 ms.
    private static func levels(_ samples: ArraySlice<Float>) -> [Float] {
        stride(from: samples.startIndex, to: samples.endIndex, by: frameSamples).map { start in
            let frame = samples[start..<min(start + frameSamples, samples.endIndex)]
            return (frame.reduce(0) { $0 + $1 * $1 } / Float(frame.count)).squareRoot()
        }
    }
}
