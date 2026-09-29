import AVFoundation
import DictationBridge
import Foundation
import SpeechBench
import TranscriptionCore

/// Records the bake-off prompts through the hot mic, runs every engine on the same clips, and
/// writes `Documents/bench/results.json`. Clips stay until Jack deletes them.
@MainActor
final class BenchModel: ObservableObject {
    @Published private(set) var recordingPromptID: String?
    @Published private(set) var clipSeconds: [String: Double] = [:]
    @Published private(set) var running = false
    @Published private(set) var status: String?
    @Published private(set) var report: BenchReport?
    private var startingMic = false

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
            if app.phase == .armed {
                startRecording(prompt, using: app)
            } else if !startingMic {
                // Taps must always do something visible: arm first, then record.
                startingMic = true
                status = "Starting the mic…"
                Task {
                    await app.arm()
                    startingMic = false
                    if app.phase == .armed {
                        startRecording(prompt, using: app)
                    } else {
                        status = "Couldn't start the mic. Turn it on, then tap a prompt."
                    }
                }
            }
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
        var samples = await pass("parakeet-v3", label: "Parakeet", clips: clips) { url in
            try await app.transcription.rawTranscribe(url, modelID: TranscriptionModelID.parakeetV3)
        }
        // An engine that can't load is skipped, and the other engines' results are still saved.
        var skipped: [String] = []
        var engineLoadMS: [String: Int] = [:]

        status = "Loading Apple's on-device recognizer…"
        do {
            let apple = try await AppleSpeechEngine.load()
            // One untimed pass, so first-call setup doesn't count against Apple.
            _ = try? await apple.transcribe(clipURL(clips[0].id))
            samples += await pass("apple-on-device", label: "Apple", clips: clips) { url in
                try await apple.transcribe(url)
            }
        } catch {
            skipped.append("Apple skipped: \(error.localizedDescription)")
        }

        status = "Loading WhisperKit. The first run downloads and compiles the model and can take minutes. Keep Scrawl open."
        do {
            let whisper = try await WhisperKitEngine.load()
            // One untimed pass, so first-call setup doesn't count against WhisperKit.
            _ = try? await whisper.transcribe(clipURL(clips[0].id))
            samples += await pass("whisperkit/\(whisper.modelName)", label: "WhisperKit", clips: clips) { url in
                try await whisper.transcribe(url)
            }
        } catch {
            skipped.append("WhisperKit skipped: \(error.localizedDescription)")
        }

        await enginePass(
            id: TranscriptionModelID.parakeetUltra,
            label: "Ultra",
            clips: clips,
            using: app,
            samples: &samples,
            skipped: &skipped,
            engineLoadMS: &engineLoadMS
        )
        await enginePass(
            id: TranscriptionModelID.moonshineMedium,
            label: "Moonshine",
            clips: clips,
            using: app,
            samples: &samples,
            skipped: &skipped,
            engineLoadMS: &engineLoadMS
        )
        await enginePass(
            id: TranscriptionModelID.parakeetTDT110M,
            label: "110M",
            clips: clips,
            using: app,
            samples: &samples,
            skipped: &skipped,
            engineLoadMS: &engineLoadMS
        )

        save(
            BenchReport(createdAt: Date(), samples: samples, engineLoadMS: engineLoadMS),
            skipped: skipped
        )
    }

    /// One picker-provider pass: an undownloaded engine is skipped with directions instead
    /// of silently downloading hundreds of megabytes mid-benchmark.
    private func enginePass(
        id: String,
        label: String,
        clips: [BenchPrompt],
        using app: AppModel,
        samples: inout [BenchSample],
        skipped: inout [String],
        engineLoadMS: inout [String: Int]
    ) async {
        guard app.transcription.isEngineReady(id) else {
            skipped.append("\(label) skipped: download it in Settings first.")
            return
        }
        status = "Loading \(label)…"
        do {
            let loadStartedAt = Date()
            // One untimed pass, so first-call setup doesn't count against the engine.
            _ = try await app.transcription.rawTranscribe(clipURL(clips[0].id), modelID: id)
            engineLoadMS[id] = Int(Date().timeIntervalSince(loadStartedAt) * 1000)
            samples += await pass(id, label: label, clips: clips) { url in
                try await app.transcription.rawTranscribe(url, modelID: id)
            }
        } catch {
            skipped.append("\(label) skipped: \(error.localizedDescription)")
        }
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
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-\(UUID().uuidString).caf")
            try app.engine.beginCapture(to: url)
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

    private func pass(
        _ engine: String,
        label: String,
        clips: [BenchPrompt],
        transcribe: (URL) async throws -> String
    ) async -> [BenchSample] {
        var samples: [BenchSample] = []
        for prompt in clips {
            status = "\(label): \(prompt.id)"
            await samples.append(sample(engine: engine, prompt: prompt, transcribe: transcribe))
        }
        return samples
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

    private func save(_ report: BenchReport, skipped: [String]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            try encoder.encode(report).write(to: reportURL, options: .atomic)
            self.report = report
            status = (["Done. Results saved."] + skipped).joined(separator: " ")
        } catch {
            status = "Couldn't save results: \(error.localizedDescription)"
        }
    }
}
