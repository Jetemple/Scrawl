@testable import AppUI
@testable import AudioCapture
import AVFoundation
import os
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
///
/// `SCRAWL_BENCH_REALTIME=1` writes each clip to disk at the speed it was spoken while the provider follows it, the
/// way the app records. The transcription time is then only the wait after the last word.
///
/// `SCRAWL_BENCH_STOP=1` replays a hotkey stop 300 ms before the end of each clip: the rest arrives at the speed it
/// was spoken, the microphone closes when the app would close it, and the time from the stop to the text is measured.
///
/// `SCRAWL_BENCH_VOCABULARY=Codex,Anduril` passes those words to the model, as the dictionary does in the app.
final class AudioBenchmarkTests: XCTestCase {
    private struct ClipResult: Codable {
        let seconds: Double
        let analysisMS: Double
        let transcriptionMS: Double
        let text: String
        var micOpenMS: Double?
        var stopToTextMS: Double?
    }

    private let vocabulary = (ProcessInfo.processInfo.environment["SCRAWL_BENCH_VOCABULARY"] ?? "")
        .split(separator: ",")
        .map(String.init)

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
            try await Task.sleep(for: .seconds(idleSeconds))
            if environment["SCRAWL_BENCH_STOP"] == "1" {
                results[clip.lastPathComponent] = try await replayStop(of: clip, to: copy, with: provider)
                continue
            }
            if environment["SCRAWL_BENCH_REALTIME"] == "1" {
                try await record(clip, to: copy, followedBy: provider)
            } else {
                try FileManager.default.copyItem(at: clip, to: copy)
            }
            results[clip.lastPathComponent] = await measure(copy, with: provider)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(results).write(to: URL(filePath: outputPath))
        printSummary(of: Array(results.values))
    }

    /// Writes `clip` in the 300 ms steps the recorder uses.
    private func record(_ clip: URL, to copy: URL, followedBy provider: ParakeetTranscriptionProvider) async throws {
        let bytes = try Data(contentsOf: clip)
        var written = min(4096, bytes.count)
        try bytes.prefix(written).write(to: copy)
        await provider.followRecording(at: copy, modelID: TranscriptionModelID.parakeetV3, vocabulary: vocabulary)
        let file = try FileHandle(forWritingTo: copy)
        defer { try? file.close() }
        try file.seekToEnd()
        while written < bytes.count {
            try await Task.sleep(for: .milliseconds(300))
            let next = min(written + 9600, bytes.count)
            try file.write(contentsOf: bytes[written..<next])
            written = next
        }
    }

    private func replayStop(of clip: URL, to copy: URL, with provider: ParakeetTranscriptionProvider) async throws -> ClipResult? {
        let audio = try AudioLevelAnalyzer.samples(fromFileURL: clip).withUnsafeBytes { Data($0) }
        let pieceBytes = 640
        let pieceSeconds = 0.02
        let pieces = stride(from: 0, to: audio.count, by: pieceBytes).map { audio[$0..<min($0 + pieceBytes, audio.count)] }
        // Live audio reaches the app about 60 ms late, so the 300 ms after a stop bring in 240 ms of it.
        let latePieces = 3
        let stop = max(latePieces, pieces.count - 15 + latePieces)
        var detector = TrailingSpeechDetector()
        var writer = try WAVFileWriter(url: copy, sampleRate: 16000, channels: 1)
        func record(_ index: Int) throws {
            try writer.append(pieces[index])
            detector.add(decibels: MicrophoneRecorder.decibels(of: Data(pieces[index])), at: Double(index + 1) * pieceSeconds)
        }

        // The last 10 seconds arrive at the speed they were spoken: the provider works on them before the stop.
        let followedPieces = 500
        let followedFrom = max(1, stop - latePieces - followedPieces)
        for index in 0..<followedFrom {
            try record(index)
        }
        await provider.followRecording(at: copy, modelID: TranscriptionModelID.parakeetV3, vocabulary: vocabulary)
        let clock = ContinuousClock()
        let followedAt = clock.now
        for index in followedFrom..<stop - latePieces {
            let arrival = followedAt + .milliseconds(20 * (index - followedFrom + 1))
            try await Task.sleep(until: arrival, tolerance: .milliseconds(1), clock: clock)
            try record(index)
        }
        detector.stopRequested(at: Double(stop) * pieceSeconds)
        let stoppedAt = clock.now
        await provider.recordingIsEnding(at: copy)
        let speechHasEnded = OSAllocatedUnfairLock(initialState: false)
        Task {
            let ended = await provider.speechHasEnded(at: copy)
            speechHasEnded.withLock { $0 = ended }
        }
        for index in stop - latePieces..<pieces.count {
            let arrival = stoppedAt + .milliseconds(20 * (index - stop + latePieces + 1))
            try await Task.sleep(until: arrival, tolerance: .milliseconds(1), clock: clock)
            try record(index)
            if detector.hasGoneQuiet(at: Double(index + 1) * pieceSeconds) || speechHasEnded.withLock({ $0 }) {
                break
            }
        }
        try writer.finish()
        let closedAt = clock.now
        var result = await measure(copy, with: provider)
        result?.micOpenMS = stoppedAt.duration(to: closedAt) / .milliseconds(1)
        result?.stopToTextMS = stoppedAt.duration(to: clock.now) / .milliseconds(1)
        return result
    }

    /// Nil when the app would not have typed anything for this clip.
    private func measure(_ url: URL, with provider: ParakeetTranscriptionProvider) async -> ClipResult? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let clock = ContinuousClock()
        let startedAt = clock.now
        guard await (try? AudioCaptureService().analyzeCaptureFile(at: url)) != nil else { return nil }
        let analyzedAt = clock.now
        let request = TranscriptionRequest(
            audioFileURL: url,
            modelID: TranscriptionModelID.parakeetV3,
            vocabulary: vocabulary
        )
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
            let waits = group.compactMap(\.stopToTextMS)
            if !waits.isEmpty {
                print(String(format: "  stop to text %.1f ms, microphone open %.1f ms", median(waits), median(group.compactMap(\.micOpenMS))))
            }
        }
    }

    private func median(_ values: [Double]) -> Double {
        values.sorted()[values.count / 2]
    }
}
