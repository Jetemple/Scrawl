import Foundation

public enum TranscriptionProgressPhase: Sendable, Equatable {
    case loadingModel
    case transcribing
    case retryingOnCPU
}

public struct TranscriptionProgressEvent: Sendable, Equatable {
    public var phase: TranscriptionProgressPhase
    public var modelID: String
    public var elapsedMS: Int

    public init(phase: TranscriptionProgressPhase, modelID: String, elapsedMS: Int) {
        self.phase = phase
        self.modelID = modelID
        self.elapsedMS = elapsedMS
    }
}

public struct TranscriptionRequest: Sendable {
    public var audioFileURL: URL
    public var modelID: String
    public var language: String
    public var promptContext: String?
    /// Names and jargon the provider should listen for.
    public var vocabulary: [String]
    public var progressHandler: (@Sendable (TranscriptionProgressEvent) -> Void)?

    public init(
        audioFileURL: URL,
        modelID: String,
        language: String = "en",
        promptContext: String? = nil,
        vocabulary: [String] = [],
        progressHandler: (@Sendable (TranscriptionProgressEvent) -> Void)? = nil
    ) {
        self.audioFileURL = audioFileURL
        self.modelID = modelID
        self.language = language
        self.promptContext = promptContext
        self.vocabulary = vocabulary
        self.progressHandler = progressHandler
    }
}

public struct TranscriptionResult: Sendable {
    public var text: String
    public var latencyMS: Int

    public init(text: String, latencyMS: Int) {
        self.text = text
        self.latencyMS = latencyMS
    }
}

public enum ModelPreparationPhase: Sendable, Equatable {
    case checkingCache
    case downloading
    case optimizing
}

public struct ModelPreparationProgress: Sendable, Equatable {
    public var fractionCompleted: Double?
    public var phase: ModelPreparationPhase

    public init(fractionCompleted: Double?, phase: ModelPreparationPhase) {
        self.fractionCompleted = fractionCompleted
        self.phase = phase
    }
}

public typealias ModelPreparationProgressHandler = @Sendable (ModelPreparationProgress) -> Void

public enum TranscriptionError: Error {
    case providerUnavailable
    case modelMissing(String)
    case noSpeechDetected
    case executionFailed(String)
    case timedOut(seconds: Int)
}

public enum TranscriptionModelID {
    public static let parakeetV3 = "parakeet-v3"
    public static let parakeetUltra = "parakeet-ultra"
    public static let moonshineMedium = "moonshine-medium"
    public static let whisperTurbo = "whisper-turbo"
    public static let parakeetTDT110M = "parakeet-tdt-110m"
}

public struct TranscriptionEngine: Sendable, Equatable, Identifiable {
    public var id: String { modelID }
    public let modelID: String
    public let displayName: String
    public let downloadSize: String
    public let blurb: String

    public static let defaultEngine = TranscriptionEngine(
        modelID: TranscriptionModelID.parakeetUltra,
        displayName: "Parakeet Ultra",
        downloadSize: "≈600 MB",
        blurb: "Best accuracy in the Parakeet family. The default."
    )

    public static let all: [TranscriptionEngine] = [
        TranscriptionEngine(
            modelID: TranscriptionModelID.parakeetV3,
            displayName: "Parakeet v3",
            downloadSize: "≈600 MB",
            blurb: "Balanced accuracy and speed."
        ),
        defaultEngine,
        TranscriptionEngine(
            modelID: TranscriptionModelID.moonshineMedium,
            displayName: "Moonshine Medium",
            downloadSize: "≈200 MB",
            blurb: "Smallest download. Feels instant on short clips."
        ),
        TranscriptionEngine(
            modelID: TranscriptionModelID.whisperTurbo,
            displayName: "Whisper Turbo",
            downloadSize: "≈630 MB",
            blurb: "Most robust on noise and accents. Slower."
        ),
        TranscriptionEngine(
            modelID: TranscriptionModelID.parakeetTDT110M,
            displayName: "Parakeet 110M",
            downloadSize: "≈400 MB",
            blurb: "Lightest on memory. Loads fastest."
        ),
    ]
}

extension TranscriptionError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .providerUnavailable:
            "whisper-cli is not available."
        case let .modelMissing(modelID):
            "Whisper model '\(modelID)' is not installed."
        case .noSpeechDetected:
            "No speech was detected. Try again and speak a little longer."
        case let .executionFailed(message):
            message
        case let .timedOut(seconds):
            "Transcription timed out after \(seconds)s. Try a shorter clip or a smaller model."
        }
    }
}

public protocol TranscriptionProvider: Sendable {
    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult
}

/// A provider that can start on a recording before it is finished, so less work is left when it stops.
public protocol RecordingFollowingProvider: TranscriptionProvider {
    /// Transcribes the recording at `url` while it is being written. A later `transcribe` call for the
    /// same file picks up from there.
    func followRecording(at url: URL, modelID: String, vocabulary: [String]) async
    /// Call when the recording at `url` was asked to stop but the microphone is still open. The provider
    /// transcribes what is there, and `transcribe` uses that text if only silence follows.
    func recordingIsEnding(at url: URL) async
    /// Waits, after `recordingIsEnding`, until the provider knows more. True if the last word was already said,
    /// so the microphone can close even when music or noise keeps the room from going quiet.
    func speechHasEnded(at url: URL) async -> Bool
}

public protocol ModelRetainingTranscriptionProvider: TranscriptionProvider {
    func warmUp(modelID: String, language: String) async
    func prepareModel(
        modelID: String,
        language: String,
        progressHandler: ModelPreparationProgressHandler?
    ) async throws
    func setIdleOffloadSeconds(_ seconds: TimeInterval?) async
    func shutdown(modelID: String) async
    func shutdown() async
}

public extension ModelRetainingTranscriptionProvider {
    func prepareModel(
        modelID: String,
        language: String,
        progressHandler _: ModelPreparationProgressHandler? = nil
    ) async throws {
        await warmUp(modelID: modelID, language: language)
    }

    func shutdown(modelID _: String) async {
        await shutdown()
    }
}
