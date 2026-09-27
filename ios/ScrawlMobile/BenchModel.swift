import AVFoundation
import DictationBridge
import Foundation
import SpeechBench

/// Records the bake-off prompts through the hot mic, runs both engines on the same clips, and
/// writes `Documents/bench/results.json`. Clips stay until Jack deletes them.
@MainActor
final class BenchModel: ObservableObject {
    @Published private(set) var recordingPromptID: String?
    @Published private(set) var clipSeconds: [String: Double] = [:]
    @Published private(set) var running = false
    @Published private(set) var status: String?
    @Published private(set) var report: BenchReport?

    private let directory = URL.documentsDirectory.appendingPathComponent("bench", isDirectory: true)

    init() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for prompt in BenchPrompts.all {
            if let file = try? AVAudioFile(forReading: clipURL(prompt.id)) {
                clipSeconds[prompt.id] = Double(file.length) / file.processingFormat.sampleRate
            }
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: reportURL) {
            report = try? decoder.decode(BenchReport.self, from: data)
        }
    }

    func toggleRecording(_ prompt: BenchPrompt, using app: AppModel) {
        if recordingPromptID == prompt.id {
            finishRecording(prompt, using: app)
        } else if recordingPromptID == nil, !running {
            startRecording(prompt, using: app)
        }
    }

    /// Called when the screen goes away mid-recording.
    func cancelRecording(using app: AppModel) {
        guard recordingPromptID != nil else { return }
        app.engine.cancelCapture()
        recordingPromptID = nil
    }

    func deleteClips() {
        for prompt in BenchPrompts.all {
            try? FileManager.default.removeItem(at: clipURL(prompt.id))
        }
        clipSeconds = [:]
        status = nil
    }

    func run(using app: AppModel) async {
        guard !running, recordingPromptID == nil else { return }
        let clips = BenchPrompts.all.filter { clipSeconds[$0.id] != nil }
        guard !clips.isEmpty else {
            status = "Record at least one prompt first."
            return
        }
        guard app.transcription.isModelReady else {
            status = "Download the speech model first."
            return
        }
        running = true
        defer { running = false }

        status = "Warming up Parakeet…"
        await app.transcription.warmUp()
        var samples: [BenchSample] = []
        for prompt in clips {
            status = "Parakeet: \(prompt.id)"
            let result = await sample(engine: "parakeet-v3", prompt: prompt) { url in
                try await app.transcription.rawTranscribe(url)
            }
            samples.append(result)
        }

        status = "Loading WhisperKit. The first run downloads and compiles the model and can take minutes. Keep Scrawl open."
        let whisper: WhisperKitEngine
        do {
            whisper = try await WhisperKitEngine.load()
        } catch {
            status = "WhisperKit failed to load: \(error.localizedDescription)"
            return
        }
        // One untimed pass, so first-call setup doesn't count against WhisperKit.
        _ = try? await whisper.transcribe(clipURL(clips[0].id))
        for prompt in clips {
            status = "WhisperKit: \(prompt.id)"
            let result = await sample(engine: "whisperkit/\(whisper.modelName)", prompt: prompt) { url in
                try await whisper.transcribe(url)
            }
            samples.append(result)
        }

        save(BenchReport(createdAt: Date(), samples: samples))
    }

    private var reportURL: URL {
        directory.appendingPathComponent("results.json")
    }

    private func clipURL(_ promptID: String) -> URL {
        directory.appendingPathComponent("\(promptID).caf")
    }

    private func startRecording(_ prompt: BenchPrompt, using app: AppModel) {
        guard app.phase == .armed else {
            status = "Turn on the mic first."
            return
        }
        do {
            try app.engine.beginCapture()
            app.noteActivity()
            recordingPromptID = prompt.id
            status = nil
        } catch {
            status = "Couldn't start recording: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }

    private func finishRecording(_ prompt: BenchPrompt, using app: AppModel) {
        recordingPromptID = nil
        app.noteActivity()
        guard let audio = app.engine.endCapture() else {
            status = "No audio was captured."
            return
        }
        let destination = clipURL(prompt.id)
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.moveItem(at: audio.fileURL, to: destination)
            clipSeconds[prompt.id] = audio.duration
        } catch {
            try? FileManager.default.removeItem(at: audio.fileURL)
            status = "Couldn't save the clip: \(error.localizedDescription)"
        }
    }

    /// A failed transcription scores as empty text (WER 1.0), so failures count against the engine.
    private func sample(
        engine: String,
        prompt: BenchPrompt,
        transcribe: (URL) async throws -> String
    ) async -> BenchSample {
        let startedAt = Date()
        let hypothesis = (try? await transcribe(clipURL(prompt.id))) ?? ""
        return BenchSample(
            promptID: prompt.id,
            engine: engine,
            hypothesis: hypothesis,
            wer: WordErrorRate.compute(reference: prompt.text, hypothesis: hypothesis),
            latencyMS: Int(Date().timeIntervalSince(startedAt) * 1000),
            audioSeconds: clipSeconds[prompt.id] ?? 0
        )
    }

    private func save(_ report: BenchReport) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            try encoder.encode(report).write(to: reportURL, options: .atomic)
            self.report = report
            status = "Done. Results saved."
        } catch {
            status = "Couldn't save results: \(error.localizedDescription)"
        }
    }
}
