import DictationBridge
import DictionaryStore
import Foundation
import ParakeetProvider
import TranscriptHistoryStore
import TranscriptionCore
import WritingStyle

enum TranscriptionServiceError: LocalizedError {
    case modelNotDownloaded
    case noSpeech
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .modelNotDownloaded: "Download the speech model in the Scrawl app first."
        case .noSpeech: "No speech was detected. Try again and speak a little longer."
        case let .failed(message): message
        }
    }
}

/// Parakeet v3 on device, then the Mac app's dictionary replacements, then local history.
final class TranscriptionService: DictationTranscriber, @unchecked Sendable {
    let history: TranscriptHistoryStoring
    private let provider = ParakeetTranscriptionProvider()
    let dictionary: DictionaryStoring
    private let log: DiagnosticsLog

    private let styleLock = NSLock()
    private var storedWritingStyle: WritingStyle = .formal

    var writingStyle: WritingStyle {
        get {
            styleLock.lock()
            defer { styleLock.unlock() }
            return storedWritingStyle
        }
        set {
            styleLock.lock()
            defer { styleLock.unlock() }
            storedWritingStyle = newValue
        }
    }

    init(log: DiagnosticsLog = .shared) {
        let directory = URL.applicationSupportDirectory.appendingPathComponent("Scrawl", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        history = JSONTranscriptHistoryStore(fileURL: directory.appendingPathComponent("history.json"))
        dictionary = JSONDictionaryStore(fileURL: directory.appendingPathComponent("dictionary.json"))
        // First launch only: an empty store gets the bake-off corrections. Later launches
        // (and the future dictionary editor) own their entries after that.
        try? DictionarySeed.ensureSeeded(dictionary)
        self.log = log
    }

    var isModelReady: Bool {
        ParakeetTranscriptionProvider.parakeetV3CacheIsComplete()
    }

    func prepareModel(progress: @escaping @Sendable (Double?) -> Void) async throws {
        try await provider.prepareModel(modelID: TranscriptionModelID.parakeetV3, language: "en") { update in
            progress(update.fractionCompleted)
        }
    }

    func warmUp() async {
        await provider.warmUp(modelID: TranscriptionModelID.parakeetV3, language: "en")
    }

    /// Parakeet only: no dictionary, no history. The bake-off scores this.
    func rawTranscribe(_ url: URL) async throws -> String {
        do {
            let request = TranscriptionRequest(audioFileURL: url, modelID: TranscriptionModelID.parakeetV3)
            return try await provider.transcribe(request).text
        } catch TranscriptionError.noSpeechDetected {
            throw TranscriptionServiceError.noSpeech
        }
    }

    /// Keep the audio for a retry unless the failure was "no speech": a re-run of the same clip
    /// would just fail the same way.
    func keepsAudio(after error: Error) -> Bool {
        guard let serviceError = error as? TranscriptionServiceError else { return true }
        if case .noSpeech = serviceError { return false }
        return true
    }

    func transcribe(_ audio: CapturedAudio) async throws -> String {
        guard isModelReady else { throw TranscriptionServiceError.modelNotDownloaded }
        let startedAt = Date()
        do {
            let raw = try await rawTranscribe(audio.fileURL)
            let corrected = dictionary.apply(to: raw)
            let text = WritingStyleFormatter.apply(style: writingStyle, to: corrected)
            let latencyMS = Int(Date().timeIntervalSince(startedAt) * 1000)
            try? history.add(TranscriptRecord(
                id: UUID(),
                createdAt: Date(),
                text: text,
                recordingDurationMS: Int(audio.duration * 1000),
                transcriptionLatencyMS: latencyMS
            ))
            log.record("transcribed", [
                "seconds": audio.duration,
                "latencyMS": latencyMS,
                "words": text.split(separator: " ").count,
                "raw": raw,
            ])
            return text
        } catch TranscriptionServiceError.noSpeech {
            log.record("noSpeech", ["seconds": audio.duration])
            throw TranscriptionServiceError.noSpeech
        } catch {
            log.record("transcriptionFailed", ["error": String(describing: error)])
            throw TranscriptionServiceError.failed(
                (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            )
        }
    }
}
