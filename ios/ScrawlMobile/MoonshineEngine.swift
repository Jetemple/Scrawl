import AVFoundation
import Foundation
import MoonshineVoice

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
