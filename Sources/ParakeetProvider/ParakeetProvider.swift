import Foundation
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

public final class ParakeetTranscriptionProvider: ModelRetainingTranscriptionProvider, @unchecked Sendable {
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

            // Parakeet v3 does not consume Scrawl's promptContext vocabulary biasing. Whisper keeps
            // that behavior when a whisper.cpp model is selected.
            let samples = try AudioConverter().resampleAudioFile(request.audioFileURL)
            guard !AudioEnergyGate.isSilent(samples) else {
                throw TranscriptionError.noSpeechDetected
            }
            guard let session = session(for: request.modelID) else {
                throw TranscriptionError.providerUnavailable
            }
            let text = try await session.transcribe(samples: samples) {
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
    private actor ParakeetModelSession {
        private let version: AsrModelVersion
        private var asrManager: AsrManager?

        init(version: AsrModelVersion) {
            self.version = version
        }

        private var idleOffloadSeconds: TimeInterval?
        private var idleTask: Task<Void, Never>?
        private var activityGeneration: UInt64 = 0
        private var inFlightTranscriptions = 0

        func warmUp(progressHandler: ModelPreparationProgressHandler?) async throws {
            _ = try await loadManager(version: version, progressHandler: progressHandler)
            scheduleOffload()
        }

        func transcribe(samples: [Float], didLoadModel: @Sendable () -> Void) async throws -> String {
            let manager = try await loadManager(version: version, progressHandler: nil)
            didLoadModel()

            inFlightTranscriptions += 1
            defer {
                inFlightTranscriptions -= 1
                scheduleOffload()
            }

            let decoderLayers = await manager.decoderLayerCount
            var decoderState = TdtDecoderState.make(decoderLayers: decoderLayers)
            let result = try await manager.transcribe(samples, decoderState: &decoderState)
            return result.text
        }

        func setIdleOffloadSeconds(_ seconds: TimeInterval?) {
            idleOffloadSeconds = seconds
            if seconds == 0 {
                shutdown()
            } else if asrManager != nil {
                scheduleOffload()
            }
        }

        func shutdown() {
            idleTask?.cancel()
            idleTask = nil
            asrManager = nil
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

        private func loadManager(version: AsrModelVersion, progressHandler: ModelPreparationProgressHandler?) async throws -> AsrManager {
            if let asrManager {
                return asrManager
            }

            let fluidProgressHandler: ProgressHandler? = if let progressHandler {
                { @Sendable progress in
                    progressHandler(ParakeetDownloadProgressMapper.map(progress))
                }
            } else {
                nil
            }

            let models = try await AsrModels.downloadAndLoad(
                version: version,
                progressHandler: fluidProgressHandler
            )
            let manager = AsrManager(config: .default)
            try await manager.loadModels(models)
            asrManager = manager
            return manager
        }

        private func scheduleOffload() {
            idleTask?.cancel()
            guard let seconds = idleOffloadSeconds, seconds > 0, asrManager != nil else {
                return
            }

            activityGeneration &+= 1
            let generation = activityGeneration
            idleTask = Task { [weak self] in
                let nanoseconds = UInt64(seconds * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanoseconds)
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
                // v0.17.4 reports byte-weighted progress across the full [0, 1] range.
                return ModelPreparationProgress(
                    fractionCompleted: progress.fractionCompleted.clampedToUnitInterval,
                    phase: .downloading
                )
            case .compiling(modelName: _):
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
