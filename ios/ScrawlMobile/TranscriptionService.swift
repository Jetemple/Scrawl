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
    private static let lifetimeWordsKey = "scrawl.lifetimeWords"
    static let selectedEngineKey = "scrawl.transcriptionEngine"
    private static let whisperTurboDownloadedKey = "scrawl.whisperTurbo.downloaded"
    private static let moonshineMediumDownloadedKey = "scrawl.moonshineMedium.downloaded"

    var selectedEngineID: String {
        didSet { UserDefaults.standard.set(selectedEngineID, forKey: Self.selectedEngineKey) }
    }

    let history: TranscriptHistoryStoring
    /// Every word ever dictated. History is capped, so this accumulates separately and
    /// survives clears; seeded from retained records on first launch.
    private(set) var lifetime: LifetimeWords
    private let parakeet = ParakeetTranscriptionProvider()
    private let whisper = WhisperKitTranscriptionProvider()
    private let moonshine = MoonshineEngine.Provider()
    private lazy var registry = EngineRegistry(
        providers: [
            TranscriptionModelID.parakeetV3: parakeet,
            TranscriptionModelID.parakeetUltra: parakeet,
            TranscriptionModelID.parakeetTDT110M: parakeet,
            TranscriptionModelID.whisperTurbo: whisper,
            TranscriptionModelID.moonshineMedium: moonshine,
        ],
        fallbackID: TranscriptionModelID.parakeetV3
    )
    let dictionary: DictionaryStoring
    let styles: AppStyleStore
    private let log: DiagnosticsLog

    init(styles: AppStyleStore, log: DiagnosticsLog = .shared) {
        let directory = URL.applicationSupportDirectory.appendingPathComponent("Scrawl", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        history = JSONTranscriptHistoryStore(fileURL: directory.appendingPathComponent("history.json"))
        dictionary = JSONDictionaryStore(fileURL: directory.appendingPathComponent("dictionary.json"))
        // First launch only: an empty store gets the bake-off corrections. Later launches
        // (and the future dictionary editor) own their entries after that.
        try? DictionarySeed.ensureSeeded(dictionary)
        if let saved = UserDefaults.standard.object(forKey: Self.lifetimeWordsKey) as? Int {
            lifetime = LifetimeWords(total: saved)
        } else {
            lifetime = LifetimeWords(seedingFrom: history.records())
            UserDefaults.standard.set(lifetime.total, forKey: Self.lifetimeWordsKey)
        }
        self.styles = styles
        self.log = log
        selectedEngineID = UserDefaults.standard.string(forKey: Self.selectedEngineKey)
            ?? TranscriptionModelID.parakeetUltra
    }

    var isModelReady: Bool {
        isEngineReady(selectedEngineID)
    }

    func isEngineReady(_ modelID: String) -> Bool {
        switch modelID {
        case TranscriptionModelID.parakeetV3:
            ParakeetTranscriptionProvider.parakeetV3CacheIsComplete()
        case TranscriptionModelID.parakeetUltra, TranscriptionModelID.parakeetTDT110M:
            ParakeetTranscriptionProvider.isCacheComplete(for: modelID)
        case TranscriptionModelID.whisperTurbo:
            UserDefaults.standard.bool(forKey: Self.whisperTurboDownloadedKey)
        case TranscriptionModelID.moonshineMedium:
            UserDefaults.standard.bool(forKey: Self.moonshineMediumDownloadedKey)
        default:
            false
        }
    }

    /// On-disk model size, or nil when unknown (WhisperKit).
    func diskSize(for modelID: String) -> Int64? {
        switch modelID {
        case TranscriptionModelID.parakeetV3, TranscriptionModelID.parakeetUltra, TranscriptionModelID.parakeetTDT110M:
            ParakeetTranscriptionProvider.cacheSizeBytes(for: modelID)
        case TranscriptionModelID.moonshineMedium:
            MoonshineEngine.cacheSizeBytes()
        default:
            nil
        }
    }

    /// WhisperKit manages its own download cache opaquely, so v1 cannot delete it.
    func canDelete(_ modelID: String) -> Bool {
        modelID != TranscriptionModelID.whisperTurbo
    }

    func deleteEngine(_ modelID: String) async throws {
        switch modelID {
        case TranscriptionModelID.parakeetV3, TranscriptionModelID.parakeetUltra, TranscriptionModelID.parakeetTDT110M:
            _ = try await parakeet.deleteCachedModel(for: modelID)
        case TranscriptionModelID.moonshineMedium:
            try MoonshineEngine.deleteCache()
            UserDefaults.standard.set(false, forKey: Self.moonshineMediumDownloadedKey)
        case TranscriptionModelID.whisperTurbo:
            throw TranscriptionServiceError.failed("WhisperKit manages its own download cache.")
        default:
            throw TranscriptionServiceError.failed("Unknown engine.")
        }
    }

    func prepareModel(progress: @escaping @Sendable (Double?) -> Void) async throws {
        try await prepareEngine(selectedEngineID, progress: progress)
    }

    func prepareEngine(_ modelID: String, progress: @escaping @Sendable (Double?) -> Void) async throws {
        switch modelID {
        case TranscriptionModelID.parakeetV3, TranscriptionModelID.parakeetUltra, TranscriptionModelID.parakeetTDT110M:
            try await parakeet.prepareModel(modelID: modelID, language: "en") { update in
                progress(update.fractionCompleted)
            }
        case TranscriptionModelID.whisperTurbo:
            progress(nil)
            try await whisper.prepareModel(modelID: modelID, language: "en", progressHandler: nil)
            UserDefaults.standard.set(true, forKey: Self.whisperTurboDownloadedKey)
            progress(1.0)
        case TranscriptionModelID.moonshineMedium:
            progress(nil)
            try await moonshine.prepareModel(modelID: modelID, language: "en", progressHandler: nil)
            UserDefaults.standard.set(true, forKey: Self.moonshineMediumDownloadedKey)
            progress(1.0)
        default:
            throw TranscriptionServiceError.failed("Unknown engine.")
        }
    }

    func warmUp() async {
        let provider = registry.provider(for: selectedEngineID)
        await (provider as? ModelRetainingTranscriptionProvider)?.warmUp(modelID: selectedEngineID, language: "en")
    }

    /// No dictionary, no history. The bake-off scores this.
    func rawTranscribe(_ url: URL, modelID: String? = nil) async throws -> String {
        try await recognize(url, modelID: modelID ?? selectedEngineID, vocabulary: [])
    }

    private func recognize(_ url: URL, modelID: String, vocabulary: [String]) async throws -> String {
        do {
            let request = TranscriptionRequest(audioFileURL: url, modelID: modelID, vocabulary: vocabulary)
            return try await registry.provider(for: modelID).transcribe(request).text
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
            let raw = try await recognize(
                audio.fileURL,
                modelID: selectedEngineID,
                vocabulary: dictionary.terms().map(\.value)
            )
            let corrected = dictionary.apply(to: raw)
            let style = styles.style(for: audio.hostBundleID)
            let text = WritingStyleFormatter.apply(style: style, to: corrected)
            let latencyMS = Int(Date().timeIntervalSince(startedAt) * 1000)
            let record = TranscriptRecord(
                id: UUID(),
                createdAt: Date(),
                text: text,
                recordingDurationMS: Int(audio.duration * 1000),
                transcriptionLatencyMS: latencyMS,
                appBundleID: audio.hostBundleID
            )
            try? history.add(record)
            lifetime.add(record)
            UserDefaults.standard.set(lifetime.total, forKey: Self.lifetimeWordsKey)
            log.record("transcribed", [
                "seconds": audio.duration,
                "latencyMS": latencyMS,
                "words": text.split(separator: " ").count,
                "style": style.rawValue,
                "app": audio.hostBundleID ?? "none",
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
