import Foundation
import TranscriptionCore
import WhisperKit

/// Picker-facing WhisperKit provider. Keeps one loaded turbo pipe across clips instead of
/// reloading per dictation. Types are qualified because WhisperKit's `TranscriptionResult`
/// clashes with TranscriptionCore's, and Swift resolves type names per file.
final class WhisperKitTranscriptionProvider: TranscriptionCore.ModelRetainingTranscriptionProvider, @unchecked Sendable {
    private let box = EngineBox()

    func transcribe(_ request: TranscriptionCore.TranscriptionRequest) async throws -> TranscriptionCore.TranscriptionResult {
        let startedAt = Date()
        let text = try await loadedEngine().transcribe(request.audioFileURL)
        guard !text.isEmpty else { throw TranscriptionError.noSpeechDetected }
        return TranscriptionCore.TranscriptionResult(
            text: text,
            latencyMS: Int(Date().timeIntervalSince(startedAt) * 1000)
        )
    }

    func warmUp(modelID _: String, language _: String) async {
        _ = try? await loadedEngine()
    }

    func prepareModel(
        modelID _: String,
        language _: String,
        progressHandler _: TranscriptionCore.ModelPreparationProgressHandler?
    ) async throws {
        _ = try await loadedEngine()
    }

    func setIdleOffloadSeconds(_: TimeInterval?) async {}

    func shutdown(modelID _: String) async {
        await shutdown()
    }

    func shutdown() async {
        box.clear()
    }

    private func loadedEngine() async throws -> WhisperKitEngine {
        if let hit = box.get() {
            return hit
        }
        let engine = try await WhisperKitEngine.load()
        box.set(engine)
        return engine
    }
}

/// Synchronous lock box: `NSLock` calls stay out of async contexts.
private final class EngineBox: @unchecked Sendable {
    private var engine: WhisperKitEngine?
    private let lock = NSLock()

    func get() -> WhisperKitEngine? {
        lock.lock()
        defer { lock.unlock() }
        return engine
    }

    func set(_ engine: WhisperKitEngine) {
        lock.lock()
        defer { lock.unlock() }
        self.engine = engine
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        engine = nil
    }
}
