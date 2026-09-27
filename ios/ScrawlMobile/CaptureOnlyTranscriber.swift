import DictationBridge
import Foundation

/// Stand-in until Task 10 wires Parakeet: proves audio arrived without a model.
final class CaptureOnlyTranscriber: DictationTranscriber {
    func transcribe(_ audio: CapturedAudio) async throws -> String {
        String(format: "Captured %.1f seconds", audio.duration)
    }
}
