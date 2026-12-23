import AudioCapture
import AVFoundation
import ParakeetProvider
import TranscriptionCore
import XCTest

/// Times the audio check and the real Parakeet model on a folder of 16 kHz WAV files, and writes the transcripts so
/// that two runs can be compared.
///
/// Opt-in, because it needs the downloaded model and an Apple silicon Mac. It never downloads anything and never
/// uses the microphone. From the package root:
///
///     SCRAWL_BENCH_CLIPS=/path/to/wavs SCRAWL_BENCH_OUTPUT=/path/to/result.json \
///       swift test -c release -Xswiftc -enable-testing --filter AudioBenchmarkTests
///
/// `SCRAWL_BENCH_IDLE_SECONDS` waits before each clip. The Neural Engine is slower after a pause, which is how
/// dictation really arrives, so back-to-back timings look better than the app feels.
final class AudioBenchmarkTests: XCTestCase {
    private struct ClipResult: Codable {
        let seconds: Double
        let analysisMS: Double
        let transcriptionMS: Double
        let text: String
    }

    func testTranscribeClips() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let clipsPath = environment["SCRAWL_BENCH_CLIPS"], let outputPath = environment["SCRAWL_BENCH_OUTPUT"] else {
            throw XCTSkip("Local dictation benchmark is opt-in")
        }
        guard ParakeetTranscriptionProvider.parakeetV3CacheIsComplete() else {
            throw XCTSkip("Parakeet v3 is not downloaded")
        }
        let idleSeconds = Double(environment["SCRAWL_BENCH_IDLE_SECONDS"] ?? "") ?? 0
        let clips = try FileManager.default
            .contentsOfDirectory(at: URL(filePath: clipsPath), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "wav" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        // Rejected captures are deleted by the audio check, so it only ever sees copies.
        let workFolder = FileManager.default.temporaryDirectory.appending(path: "scrawl-bench-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workFolder) }

        let provider = ParakeetTranscriptionProvider()
        await provider.warmUp(modelID: TranscriptionModelID.parakeetV3, language: "en")

        var results: [String: ClipResult] = [:]
        for clip in clips {
            let copy = workFolder.appending(path: clip.lastPathComponent)
            try FileManager.default.copyItem(at: clip, to: copy)
            try await Task.sleep(for: .seconds(idleSeconds))
            results[clip.lastPathComponent] = await measure(copy, with: provider)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(results).write(to: URL(filePath: outputPath))
        printSummary(of: Array(results.values))
    }

    /// Nil when the app would not have typed anything for this clip.
    private func measure(_ url: URL, with provider: ParakeetTranscriptionProvider) async -> ClipResult? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let clock = ContinuousClock()
        let startedAt = clock.now
        guard await (try? AudioCaptureService().analyzeCaptureFile(at: url)) != nil else { return nil }
        let analyzedAt = clock.now
        let request = TranscriptionRequest(audioFileURL: url, modelID: TranscriptionModelID.parakeetV3)
        guard let result = try? await provider.transcribe(request) else { return nil }
        return ClipResult(
            seconds: Double(file.length) / file.fileFormat.sampleRate,
            analysisMS: startedAt.duration(to: analyzedAt) / .milliseconds(1),
            transcriptionMS: analyzedAt.duration(to: clock.now) / .milliseconds(1),
            text: result.text
        )
    }

    private func printSummary(of results: [ClipResult]) {
        for (label, range) in [("under 15 s", 0.0..<15.0), ("15-30 s", 15.0..<30.0), ("over 30 s", 30.0..<Double.infinity)] {
            let group = results.filter { range.contains($0.seconds) }
            guard !group.isEmpty else { continue }
            let analysis = median(group.map(\.analysisMS))
            let transcription = median(group.map(\.transcriptionMS))
            print(String(format: "%@: %d clips, analysis %.1f ms, transcription %.1f ms", label, group.count, analysis, transcription))
        }
    }

    private func median(_ values: [Double]) -> Double {
        values.sorted()[values.count / 2]
    }
}
