import Foundation
import os
import TranscriptionCore

#if arch(arm64)
    import FluidAudio
#endif

/// Parakeet model behind an engine ID. Ultra and the 110M hybrid share the v3 decode
/// contract through their own FluidAudio versions.
enum ParakeetModel: Sendable {
    case v3
    case ultra
    case tdt110M

    init?(modelID: String) {
        switch modelID {
        case TranscriptionModelID.parakeetV3: self = .v3
        case TranscriptionModelID.parakeetUltra: self = .ultra
        case TranscriptionModelID.parakeetTDT110M: self = .tdt110M
        default: return nil
        }
    }

    #if arch(arm64)
        var version: AsrModelVersion {
            switch self {
            case .v3: .v3
            case .ultra: .ultra
            case .tdt110M: .tdtCtc110m
            }
        }

        var repo: Repo {
            switch self {
            case .v3: .parakeetV3
            case .ultra: .parakeetUltra
            case .tdt110M: .parakeetTdtCtc110m
            }
        }
    #endif
}

public final class ParakeetTranscriptionProvider: ModelRetainingTranscriptionProvider, RecordingFollowingProvider,
    @unchecked Sendable
{
    #if arch(arm64)
        private var sessions: [String: ParakeetModelSession] = [:]
        private let sessionsLock = NSLock()

        private func session(for modelID: String) -> ParakeetModelSession? {
            guard let model = ParakeetModel(modelID: modelID) else { return nil }
            sessionsLock.lock()
            defer { sessionsLock.unlock() }
            if let existing = sessions[modelID] {
                return existing
            }
            let created = ParakeetModelSession(version: model.version)
            sessions[modelID] = created
            return created
        }

        private func snapshotSessions() -> [String: ParakeetModelSession] {
            sessionsLock.lock()
            defer { sessionsLock.unlock() }
            return sessions
        }

        private func removeSession(for modelID: String) -> ParakeetModelSession? {
            sessionsLock.lock()
            defer { sessionsLock.unlock() }
            return sessions.removeValue(forKey: modelID)
        }

        private func removeAllSessions() -> [ParakeetModelSession] {
            sessionsLock.lock()
            defer { sessionsLock.unlock() }
            let all = Array(sessions.values)
            sessions.removeAll()
            return all
        }
    #endif

    public static func isCacheComplete(for modelID: String) -> Bool {
        #if arch(arm64)
            guard let model = ParakeetModel(modelID: modelID) else { return false }
            return ParakeetModelSession.cacheIsComplete(version: model.version)
        #else
            return false
        #endif
    }

    public static func cacheSizeBytes(for modelID: String) -> Int64? {
        #if arch(arm64)
            guard let model = ParakeetModel(modelID: modelID) else { return nil }
            return ParakeetModelSession.cacheSizeBytes(version: model.version)
        #else
            return nil
        #endif
    }

    /// Cache directory for a Parakeet engine ID, or nil for non-Parakeet engines.
    public static func cacheURL(for modelID: String) -> URL? {
        #if arch(arm64)
            guard let model = ParakeetModel(modelID: modelID) else { return nil }
            return ParakeetModelSession.cacheDirectory(for: model.version)
        #else
            return nil
        #endif
    }

    public init() {}

    public func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        #if arch(arm64)
            let startedAt = Date()
            request.progressHandler?(
                TranscriptionProgressEvent(phase: .loadingModel, modelID: request.modelID, elapsedMS: 0)
            )

            // Parakeet takes the words themselves; `promptContext` is for whisper.cpp models.
            let samples = try AudioConverter().resampleAudioFile(request.audioFileURL)
            guard !AudioEnergyGate.isSilent(samples) else {
                throw TranscriptionError.noSpeechDetected
            }
            guard let session = session(for: request.modelID) else {
                throw TranscriptionError.providerUnavailable
            }
            let text = try await session.transcribe(
                samples: samples,
                recordedAt: request.audioFileURL,
                vocabulary: request.vocabulary
            ) {
                request.progressHandler?(
                    TranscriptionProgressEvent(
                        phase: .transcribing,
                        modelID: request.modelID,
                        elapsedMS: Int(Date().timeIntervalSince(startedAt) * 1000)
                    )
                )
            }
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else {
                throw TranscriptionError.noSpeechDetected
            }
            return TranscriptionResult(
                text: cleaned,
                latencyMS: Int(Date().timeIntervalSince(startedAt) * 1000)
            )
        #else
            throw TranscriptionError.providerUnavailable
        #endif
    }

    public func followRecording(at url: URL, modelID: String, vocabulary: [String]) async {
        #if arch(arm64)
            await session(for: modelID)?.followRecording(at: url, vocabulary: vocabulary)
        #endif
    }

    public func recordingIsEnding(at url: URL) async {
        #if arch(arm64)
            for session in snapshotSessions().values {
                await session.recordingIsEnding(at: url)
            }
        #endif
    }

    public func speechHasEnded(at url: URL) async -> Bool {
        #if arch(arm64)
            for session in snapshotSessions().values {
                if await session.speechHasEnded(at: url) {
                    return true
                }
            }
            return false
        #else
            return false
        #endif
    }

    public func warmUp(modelID: String, language _: String) async {
        #if arch(arm64)
            guard let session = session(for: modelID) else { return }
            try? await session.warmUp(progressHandler: nil)
        #endif
    }

    public func prepareModel(
        modelID: String,
        language _: String,
        progressHandler: ModelPreparationProgressHandler?
    ) async throws {
        #if arch(arm64)
            guard let session = session(for: modelID) else { return }
            try await session.warmUp(progressHandler: progressHandler)
        #else
            throw TranscriptionError.providerUnavailable
        #endif
    }

    public func setIdleOffloadSeconds(_ seconds: TimeInterval?) async {
        #if arch(arm64)
            for session in snapshotSessions().values {
                await session.setIdleOffloadSeconds(seconds)
            }
        #endif
    }

    public func shutdown(modelID: String) async {
        #if arch(arm64)
            await removeSession(for: modelID)?.shutdown()
        #endif
    }

    public func shutdown() async {
        #if arch(arm64)
            for session in removeAllSessions() {
                await session.shutdown()
            }
        #endif
    }

    public func deleteCachedParakeetV3Model() async throws -> ParakeetModelCacheDeletionResult {
        try await deleteCachedModel(for: TranscriptionModelID.parakeetV3)
    }

    public func deleteCachedModel(for modelID: String) async throws -> ParakeetModelCacheDeletionResult {
        #if arch(arm64)
            guard let model = ParakeetModel(modelID: modelID) else {
                return ParakeetModelCacheDeletionResult(sizeBytes: nil)
            }
            await shutdown(modelID: modelID)
            return try ParakeetModelSession.deleteCache(version: model.version, repo: model.repo)
        #else
            return ParakeetModelCacheDeletionResult(sizeBytes: nil)
        #endif
    }

    public static func parakeetV3CacheExists() -> Bool {
        #if arch(arm64)
            return ParakeetModelSession.parakeetV3CacheExists()
        #else
            return false
        #endif
    }

    public static func parakeetV3CacheIsComplete() -> Bool {
        #if arch(arm64)
            return ParakeetModelSession.parakeetV3CacheIsComplete()
        #else
            return false
        #endif
    }

    public static func parakeetV3CacheSizeBytes() -> Int64? {
        #if arch(arm64)
            return ParakeetModelSession.parakeetV3CacheSizeBytes()
        #else
            return nil
        #endif
    }

    public static func deleteParakeetV3Cache() throws -> ParakeetModelCacheDeletionResult {
        #if arch(arm64)
            return try ParakeetModelSession.deleteParakeetV3Cache()
        #else
            return ParakeetModelCacheDeletionResult(sizeBytes: nil)
        #endif
    }
}

public struct ParakeetModelCacheDeletionResult: Equatable, Sendable {
    public let sizeBytes: Int64?

    public init(sizeBytes: Int64?) {
        self.sizeBytes = sizeBytes
    }
}

#if arch(arm64)
    private extension SpokenToken {
        static func tokens(from result: ASRResult) -> [SpokenToken] {
            (result.tokenTimings ?? []).map { SpokenToken(text: $0.token, start: $0.startTime, end: $0.endTime) }
        }
    }

    private actor ParakeetModelSession {
        private struct Loaded {
            let manager: AsrManager
            let models: AsrModels
        }

        private struct Decoded {
            let text: String
            let tokens: [SpokenToken]
        }

        private static let log = Logger(subsystem: "com.jetemple.scrawl", category: "Dictionary")
        private static let failureLog = Logger(subsystem: "com.jetemple.scrawl", category: "FailedRecordings")

        private let version: AsrModelVersion
        private var loaded: Loaded?
        private var loadTask: Task<Loaded, Error>?
        private var idleOffloadSeconds: TimeInterval?
        private var idleTask: Task<Void, Never>?
        private var activityGeneration: UInt64 = 0
        private var inFlightTranscriptions = 0
        private var follower: RecordingFollower?

        init(version: AsrModelVersion) {
            self.version = version
        }

        func warmUp(progressHandler: ModelPreparationProgressHandler?) async throws {
            _ = try await loadManager(progressHandler: progressHandler)
            scheduleOffload()
        }

        func followRecording(at url: URL, vocabulary: [String]) async {
            _ = await follower?.stop()
            let follower = RecordingFollower(url: url) { [weak self] samples in
                guard let self else { throw CancellationError() }
                return try await decode(samples, vocabulary: vocabulary).tokens
            }
            self.follower = follower
            await follower.start()
        }

        func recordingIsEnding(at url: URL) async {
            guard let follower, follower.url == url else { return }
            await follower.recordingIsEnding()
        }

        func speechHasEnded(at url: URL) async -> Bool {
            guard let follower, follower.url == url else { return false }
            return await follower.speechHasEnded()
        }

        func transcribe(
            samples: [Float],
            recordedAt url: URL,
            vocabulary: [String],
            didLoadModel: @Sendable () -> Void
        ) async throws -> String {
            var transcript: GrowingTranscript?
            if let follower, follower.url == url {
                self.follower = nil
                if let text = await follower.textIfOnlySilenceFollowed(in: samples) {
                    didLoadModel()
                    return text
                }
                transcript = await follower.stop()
            }
            guard let transcript, transcript.canFinish(sampleCount: samples.count) else {
                return try await finalDecode(samples, vocabulary: vocabulary, didLoadModel: didLoadModel).text
            }
            let start = transcript.tailStart(sampleCount: samples.count)
            let tail = try await finalDecode(
                Array(samples[start...]),
                vocabulary: vocabulary,
                didLoadModel: didLoadModel
            )
            return transcript.text(tail: tail.tokens, sampleCount: samples.count)
        }

        /// The decode the paste is waiting for.
        private func finalDecode(
            _ samples: [Float],
            vocabulary: [String],
            didLoadModel: @Sendable () -> Void
        ) async throws -> Decoded {
            try await tryingTwice {
                try await decode(samples, vocabulary: vocabulary, didLoadModel: didLoadModel)
            } beforeSecondTry: { error in
                Self.failureLog.error("Decode failed, trying again: \(error.localizedDescription, privacy: .public)")
                // The loaded copy may be what is broken, so the second try gets a fresh one.
                if inFlightTranscriptions == 0 {
                    loaded = nil
                }
            }
        }

        private func decode(
            _ samples: [Float],
            vocabulary: [String],
            didLoadModel: @Sendable () -> Void = {}
        ) async throws -> Decoded {
            let loaded = try await loadManager(progressHandler: nil)
            didLoadModel()

            inFlightTranscriptions += 1
            defer {
                inFlightTranscriptions -= 1
                scheduleOffload()
            }

            let result = try await Self.transcribe(samples, with: loaded.manager)
            let tokens = SpokenToken.tokens(from: result)
            let suspects = VocabularyCorrection.suspects(in: tokens, vocabulary: vocabulary)
            guard !suspects.isEmpty else { return Decoded(text: result.text, tokens: tokens) }

            let certain = await VocabularyCorrection.madeUp(suspects, in: tokens)
            var secondDecode: [SpokenToken] = []
            if certain.count < suspects.count, version.isV3Family {
                // A separate manager over the same loaded models, so the normal decode never favors any words.
                // Only the v3 family can favor words, so for the 110M model a second decode would hear the same again.
                let listener = AsrManager(config: .default, models: loaded.models)
                await listener.setCustomVocabulary(suspects.map { CustomVocabularyTerm(text: $0.term) })
                if let again = try? await Self.transcribe(samples, with: listener) {
                    secondDecode = SpokenToken.tokens(from: again)
                }
            }
            let corrected = VocabularyCorrection.apply(suspects, certain: certain, heardIn: secondDecode, to: tokens)
            Self.log.notice("Dictionary words: suspects=\(suspects.count) certain=\(certain.count) corrected=\(corrected != tokens)")
            guard corrected != tokens else { return Decoded(text: result.text, tokens: tokens) }
            return Decoded(text: corrected.map(\.text).joined(), tokens: corrected)
        }

        private static func transcribe(_ samples: [Float], with manager: AsrManager) async throws -> ASRResult {
            let decoderLayers = await manager.decoderLayerCount
            var decoderState = TdtDecoderState.make(decoderLayers: decoderLayers)
            return try await manager.transcribe(samples, decoderState: &decoderState)
        }

        func setIdleOffloadSeconds(_ seconds: TimeInterval?) {
            idleOffloadSeconds = seconds
            if seconds == 0 {
                shutdown()
            } else if loaded != nil {
                scheduleOffload()
            }
        }

        func shutdown() {
            if let follower {
                // Another pass would load the model again.
                self.follower = nil
                Task { await follower.stop() }
            }
            idleTask?.cancel()
            idleTask = nil
            loadTask?.cancel()
            loadTask = nil
            loaded = nil
            activityGeneration &+= 1
        }

        static func cacheDirectory(for version: AsrModelVersion) -> URL {
            if version == .v3 {
                return parakeetV3CacheURL
            }
            return AsrModels.defaultCacheDirectory(for: version)
        }

        static func cacheExists(version: AsrModelVersion) -> Bool {
            FileManager.default.fileExists(atPath: cacheDirectory(for: version).path)
        }

        static func cacheIsComplete(version: AsrModelVersion) -> Bool {
            AsrModels.modelsExist(at: cacheDirectory(for: version), version: version)
        }

        static func cacheSizeBytes(version: AsrModelVersion) -> Int64? {
            directorySizeBytes(at: cacheDirectory(for: version))
        }

        static func parakeetV3CacheExists() -> Bool {
            cacheExists(version: .v3)
        }

        static func parakeetV3CacheIsComplete() -> Bool {
            cacheIsComplete(version: .v3)
        }

        static func parakeetV3CacheSizeBytes() -> Int64? {
            cacheSizeBytes(version: .v3)
        }

        static func deleteParakeetV3Cache() throws -> ParakeetModelCacheDeletionResult {
            try deleteCache(version: .v3, repo: .parakeetV3)
        }

        static func deleteCache(version: AsrModelVersion, repo: Repo) throws -> ParakeetModelCacheDeletionResult {
            let directory = cacheDirectory(for: version)
            let sizeBytes = directorySizeBytes(at: directory)
            ModelHub.clearCache(for: repo, directory: fluidAudioModelsDirectory)
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
            return ParakeetModelCacheDeletionResult(sizeBytes: sizeBytes)
        }

        private static var fluidAudioModelsDirectory: URL {
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("FluidAudio", isDirectory: true)
                .appendingPathComponent("Models", isDirectory: true)
        }

        private static var parakeetV3CacheURL: URL {
            fluidAudioModelsDirectory.appendingPathComponent(Repo.parakeetV3.folderName, isDirectory: true)
        }

        private static func directorySizeBytes(at url: URL) -> Int64? {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                return nil
            }
            guard let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else {
                return nil
            }

            var total: Int64 = 0
            for case let fileURL as URL in enumerator {
                guard
                    let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                    values.isRegularFile == true,
                    let fileSize = values.fileSize
                else {
                    continue
                }
                total += Int64(fileSize)
            }
            return total
        }

        private func loadManager(progressHandler: ModelPreparationProgressHandler?) async throws -> Loaded {
            if let loaded {
                return loaded
            }
            if let existingTask = loadTask {
                return try await existingTask.value
            }

            let generation = activityGeneration
            let fluidProgressHandler: ProgressHandler? = if let progressHandler {
                { @Sendable progress in
                    progressHandler(ParakeetDownloadProgressMapper.map(progress))
                }
            } else {
                nil
            }

            let task = Task<Loaded, Error> { [version] in
                let models = try await AsrModels.downloadAndLoad(
                    version: version,
                    progressHandler: fluidProgressHandler
                )
                try Task.checkCancellation()
                let manager = AsrManager(config: .default)
                try await manager.loadModels(models)
                return Loaded(manager: manager, models: models)
            }
            loadTask = task

            do {
                let loaded = try await task.value
                guard activityGeneration == generation, !Task.isCancelled else {
                    throw CancellationError()
                }
                loadTask = nil
                self.loaded = loaded
                return loaded
            } catch {
                if activityGeneration == generation {
                    loadTask = nil
                }
                throw error
            }
        }

        private func scheduleOffload() {
            activityGeneration &+= 1
            let generation = activityGeneration
            idleTask?.cancel()
            idleTask = nil
            guard let seconds = idleOffloadSeconds, seconds > 0, loaded != nil else {
                return
            }

            idleTask = Task { [weak self] in
                let nanoseconds = UInt64(seconds * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanoseconds)
                guard !Task.isCancelled else { return }
                await self?.offloadIfIdle(generation: generation)
            }
        }

        private func offloadIfIdle(generation: UInt64) {
            guard generation == activityGeneration, inFlightTranscriptions == 0 else {
                return
            }
            shutdown()
        }
    }

    enum ParakeetDownloadProgressMapper {
        static func map(_ progress: DownloadProgress) -> ModelPreparationProgress {
            switch progress.phase {
            case .listing:
                return ModelPreparationProgress(fractionCompleted: nil, phase: .checkingCache)
            case let .downloading(_, totalFiles):
                guard totalFiles > 0 else {
                    return ModelPreparationProgress(fractionCompleted: nil, phase: .checkingCache)
                }
                // FluidAudio reports byte-weighted progress in [0, 0.5] for the download half
                // (it emits 0.5 * bytesDownloaded / totalBytes). Rescale to [0, 1] so
                // the bar climbs with real bytes through the one large model file, instead of
                // freezing until a whole file completes (completedFiles/totalFiles sat at ~26%
                // for minutes while the big Encoder weight downloaded).
                let byteFraction = (progress.fractionCompleted * 2).clampedToUnitInterval
                return ModelPreparationProgress(fractionCompleted: byteFraction, phase: .downloading)
            case .compiling:
                return ModelPreparationProgress(fractionCompleted: nil, phase: .optimizing)
            }
        }
    }

    private extension Double {
        var clampedToUnitInterval: Double {
            max(0, min(1, self))
        }
    }
#endif
