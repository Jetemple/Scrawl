import Foundation
import os
import Speech

/// The bake-off baseline: Apple's own recognizer, forced on-device so no audio leaves the phone.
/// If Parakeet can't beat this clearly, Scrawl isn't earning its keep.
final class AppleSpeechEngine: @unchecked Sendable {
    enum Failure: LocalizedError {
        case notAuthorized
        case unavailable

        var errorDescription: String? {
            switch self {
            case .notAuthorized: "Speech recognition is off for Scrawl in Settings."
            case .unavailable: "Apple's on-device English model isn't on this iPhone."
            }
        }
    }

    private let recognizer: SFSpeechRecognizer

    private init(recognizer: SFSpeechRecognizer) {
        self.recognizer = recognizer
    }

    /// Asks for speech recognition permission the first time.
    static func load() async throws -> AppleSpeechEngine {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else { throw Failure.notAuthorized }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.supportsOnDeviceRecognition
        else { throw Failure.unavailable }
        return AppleSpeechEngine(recognizer: recognizer)
    }

    func transcribe(_ url: URL) async throws -> String {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        return try await withCheckedThrowingContinuation { continuation in
            // The handler can fire again after the final result, e.g. with a "no speech" error.
            let resumed = OSAllocatedUnfairLock(initialState: false)
            recognizer.recognitionTask(with: request) { result, error in
                let outcome: Result<String, Error>
                if let result, result.isFinal {
                    outcome = .success(result.bestTranscription.formattedString)
                } else if let error {
                    outcome = .failure(error)
                } else {
                    return
                }
                let first = resumed.withLock { done in
                    defer { done = true }
                    return !done
                }
                if first {
                    continuation.resume(with: outcome)
                }
            }
        }
    }
}
