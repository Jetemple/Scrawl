import Foundation
import TranscriptionCore

#if arch(arm64)
    import FluidAudio
#endif

/// Rejects near-silence before the model runs. Parakeet decodes quiet room tone as a
/// high-prior token ("Yeah."), which then pastes as a fake dictation on both the Mac and iOS.
/// Anything below the threshold throws `noSpeechDetected` through the existing quiet path.
public enum AudioEnergyGate {
    /// -40 dBFS peak. Real speech (fixture peaks at 0.72) clears it with wide margin;
    /// iPhone room tone sits an order of magnitude below it.
    public static let silencePeakThreshold: Float = 0.01

    public static func isSilent(_ samples: [Float], peakThreshold: Float = silencePeakThreshold) -> Bool {
        var peak: Float = 0
        for sample in samples {
            let magnitude = abs(sample)
            if magnitude > peak {
                peak = magnitude
            }
        }
        return peak < peakThreshold
    }
}
