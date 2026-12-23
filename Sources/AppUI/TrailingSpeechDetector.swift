import Foundation

/// Tells when the speaker has already gone quiet after a hotkey stop, so the microphone can close
/// before the full grace window has run out.
///
/// Quiet is judged against the recording's own background level. When that level cannot be trusted
/// (a very short recording, or a room about as loud as speech) nothing counts as quiet and the
/// full grace window applies.
struct TrailingSpeechDetector {
    /// The microphone always stays open this long, for a word that starts right at the release.
    static let minimumWait: TimeInterval = 0.1
    /// How long the level must have been down, so a brief silence inside a word does not count.
    static let requiredQuiet: TimeInterval = 0.2

    /// Speech is taken to be at least this many times louder than the background.
    private static let speechToBackgroundRatio = 3.0
    /// Same level `AudioCaptureService` counts as active audio; anything above it is never quiet.
    private static let loudestQuietAmplitude = 0.0075
    /// About half a second of readings.
    private static let minimumBackgroundReadings = 24
    /// Fewer than this in the quiet period means readings were missed, which proves nothing.
    private static let minimumQuietReadings = 4

    private var readings: [(time: TimeInterval, amplitude: Double)] = []
    private var stop: (time: TimeInterval, quietAmplitude: Double)?

    /// The end of the last reading. Audio arrives a little late, so this trails the clock.
    var heardUntil: TimeInterval? {
        readings.last?.time
    }

    mutating func add(decibels: Float, at time: TimeInterval) {
        readings.append((time, pow(10, Double(decibels) / 20)))
    }

    /// Call when the hotkey stop arrives: the background is measured from everything before it.
    mutating func stopRequested(at time: TimeInterval) {
        guard readings.count >= Self.minimumBackgroundReadings else { return }
        let sorted = readings.map(\.amplitude).sorted()
        let background = sorted[sorted.count / 10]
        stop = (time, min(background * Self.speechToBackgroundRatio, Self.loudestQuietAmplitude))
    }

    func hasGoneQuiet(at time: TimeInterval) -> Bool {
        guard let stop, time - stop.time >= Self.minimumWait else { return false }
        let recent = readings.reversed().prefix { time - $0.time < Self.requiredQuiet }
        return recent.count >= Self.minimumQuietReadings
            && recent.allSatisfy { $0.amplitude < stop.quietAmplitude }
    }
}
