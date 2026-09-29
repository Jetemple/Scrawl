import AVFoundation
import Foundation
import MoonshineVoice
import TranscriptionCore

enum MoonshineEngineError: Error {
    case unreadableAudio
}

/// The bake-off challenger. This is the only file that imports MoonshineVoice: its
/// `DownloadProgress` clashes with FluidAudio's, and Swift resolves type names per file.
final class MoonshineEngine: @unchecked Sendable {
    /// Diagnostic label for bake-off reports.
    static let modelName = "moonshine-medium-streaming"

    private let transcriber: Transcriber

    private init(transcriber: Transcriber) {
        self.transcriber = transcriber
    }

    /// On-disk size of the downloaded model, if present.
    static func cacheSizeBytes() -> Int64? {
        guard let directory = try? ModelCache.directory(for: ModelSpec.stt(language: "en", modelArch: .mediumStreaming)),
              FileManager.default.fileExists(atPath: directory.path),
              let enumerator = FileManager.default.enumerator(
                  at: directory,
                  includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                  options: [.skipsHiddenFiles]
              )
        else { return nil }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard
                let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                values.isRegularFile == true,
                let fileSize = values.fileSize
            else { continue }
            total += Int64(fileSize)
        }
        return total
    }

    /// Removes the downloaded model so the next load fetches it again.
    static func deleteCache() throws {
        let spec = ModelSpec.stt(language: "en", modelArch: .mediumStreaming)
        let directory = try ModelCache.directory(for: spec)
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    /// Downloads about 200 MB on the first run, then reuses the model cache.
    static func load() async throws -> MoonshineEngine {
        let spec = ModelSpec.stt(language: "en", modelArch: .mediumStreaming)
        let directory = try ModelCache.directory(for: spec)
        _ = try await AssetDownloader().ensureModelPresent(root: directory, spec: spec, onProgress: nil)
        let transcriber = try Transcriber(modelPath: directory.path, modelArch: .mediumStreaming)
        return MoonshineEngine(transcriber: transcriber)
    }

    /// Batch transcription of one clip. Synchronous and blocking; callers run it off-main.
    func transcribe(_ url: URL) throws -> String {
        let (samples, sampleRate) = try Self.monoFloats(url)
        let transcript = try transcriber.transcribeWithoutStreaming(
            audioData: samples,
            sampleRate: Int32(sampleRate)
        )
        return transcript.lines.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Picker-facing provider. Keeps one loaded transcriber across clips; types here stay
    /// unambiguous because this file never imports WhisperKit or FluidAudio.
    final class Provider: ModelRetainingTranscriptionProvider, @unchecked Sendable {
        private let box = EngineBox()

        func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
            let startedAt = Date()
            let engine = try await loadedEngine()
            let url = request.audioFileURL
            let text = try await Task.detached(priority: .userInitiated) {
                try engine.transcribe(url)
            }.value
            guard !text.isEmpty else { throw TranscriptionError.noSpeechDetected }
            return TranscriptionResult(
                text: text,
                latencyMS: Int(Date().timeIntervalSince(startedAt) * 1000)
            )
        }

        func warmUp(modelID: String, language _: String) async {
            _ = try? await loadedEngine()
        }

        func prepareModel(
            modelID: String,
            language _: String,
            progressHandler: ModelPreparationProgressHandler?
        ) async throws {
            _ = try await loadedEngine()
        }

        func setIdleOffloadSeconds(_ seconds: TimeInterval?) async {}

        func shutdown(modelID: String) async {
            await shutdown()
        }

        func shutdown() async {
            box.clear()
        }

        private func loadedEngine() async throws -> MoonshineEngine {
            if let hit = box.get() {
                return hit
            }
            let engine = try await MoonshineEngine.load()
            box.set(engine)
            return engine
        }
    }

    /// Synchronous lock box: `NSLock` calls stay out of async contexts.
    private final class EngineBox: @unchecked Sendable {
        private var engine: MoonshineEngine?
        private let lock = NSLock()

        func get() -> MoonshineEngine? {
            lock.lock()
            defer { lock.unlock() }
            return engine
        }

        func set(_ engine: MoonshineEngine) {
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

    /// Mono Float32 samples at the file's native rate; the library resamples internally.
    private static func monoFloats(_ url: URL) throws -> ([Float], Int) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)
        else { throw MoonshineEngineError.unreadableAudio }
        try file.read(into: buffer)
        guard let channels = buffer.floatChannelData else { throw MoonshineEngineError.unreadableAudio }
        let channelCount = Int(buffer.format.channelCount)
        var mono = [Float](repeating: 0, count: Int(buffer.frameLength))
        for i in 0 ..< mono.count {
            var sum: Float = 0
            for c in 0 ..< channelCount {
                sum += channels[c][i]
            }
            mono[i] = sum / Float(channelCount)
        }
        return (mono, Int(format.sampleRate))
    }
}
