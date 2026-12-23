import Foundation
import os

/// Transcribes a recording while it is still being written, so only the end is left when it stops.
actor RecordingFollower {
    typealias Decode = @Sendable ([Float]) async throws -> [SpokenToken]

    private static let logger = Logger(subsystem: "com.jetemple.scrawl", category: "Timing")

    nonisolated let url: URL
    private let decode: Decode
    private let pollInterval: Duration
    private let maximumIdlePolls: Int
    private let endingPollInterval = Duration.milliseconds(20)
    private var transcript = GrowingTranscript()
    private var passes = 0
    private var task: Task<Void, Never>?
    private(set) var isFollowing = false
    /// The latest transcript made since the stop was requested, and how much of the recording it covers.
    private var headStart: (sampleCount: Int, text: Task<String, Error>)?
    private var ending: Task<Void, Never>?

    init(
        url: URL,
        pollInterval: Duration = .milliseconds(500),
        maximumIdlePolls: Int = 20,
        decode: @escaping Decode
    ) {
        self.url = url
        self.pollInterval = pollInterval
        self.maximumIdlePolls = maximumIdlePolls
        self.decode = decode
    }

    func start() {
        guard task == nil else { return }
        isFollowing = true
        task = Task { await follow() }
    }

    /// Ends the background passes and returns what they settled. Waits for a pass that is already
    /// running, so it never competes with the final decode.
    func stop() async -> GrowingTranscript {
        ending?.cancel()
        headStart?.text.cancel()
        await ending?.value
        _ = await headStart?.text.result
        task?.cancel()
        await task?.value
        Self.logger.notice(
            "Transcribed ahead: passes=\(self.passes, privacy: .public) settled=\(self.transcript.cut, privacy: .public)s"
        )
        return transcript
    }

    /// Transcribes everything recorded so far as if the recording ended here, and again whenever a sound
    /// after that has died down, until the recording is finished.
    func recordingIsEnding() {
        guard ending == nil else { return }
        task?.cancel()
        ending = Task { await transcribeEnding() }
    }

    /// The transcript started before the recording finished, or nil if `recording` has more than silence
    /// after it or it failed. `recording` is the finished recording.
    func textIfOnlySilenceFollowed(in recording: [Float]) async -> String? {
        ending?.cancel()
        await ending?.value
        guard
            let headStart,
            TrailingSilence.isSilent(recording, from: headStart.sampleCount),
            let text = try? await headStart.text.value,
            !text.isEmpty
        else {
            return nil
        }
        Self.logger.notice("Used the transcript started at the stop")
        return text
    }

    private func transcribeEnding() async {
        await task?.value
        guard let reader = GrowingWAVReader(url: url), let recorded = try? reader.sampleCount() else { return }
        headStart = (recorded, Task { try await transcribe(reader: reader, upTo: recorded) })

        guard
            let samples = try? reader.samples(in: 0..<recorded),
            let limit = TrailingSilence.limit(after: samples[...])
        else {
            return
        }
        var covered = recorded
        while await (try? Task.sleep(for: endingPollInterval)) != nil {
            guard
                let count = try? reader.sampleCount(),
                count - covered >= TrailingSilence.pauseSamples,
                let added = try? reader.samples(in: covered..<count),
                !TrailingSilence.isSilent(added[...], below: limit),
                TrailingSilence.isSilent(added.suffix(TrailingSilence.pauseSamples), below: limit)
            else {
                continue
            }
            // One decode at a time. The one running now is already out of date, but it cannot be interrupted.
            headStart?.text.cancel()
            _ = await headStart?.text.result
            guard !Task.isCancelled else { return }
            headStart = (count, Task { try await transcribe(reader: reader, upTo: count) })
            covered = count
        }
    }

    /// The transcript of the first `recorded` samples, followed by silence.
    private func transcribe(reader: GrowingWAVReader, upTo recorded: Int) async throws -> String {
        let sampleCount = recorded + TrailingSilence.paddingSamples
        let canFinish = transcript.canFinish(sampleCount: sampleCount)
        let start = canFinish ? transcript.tailStart(sampleCount: sampleCount) : 0
        let silence = [Float](repeating: 0, count: TrailingSilence.paddingSamples)
        let tail = try await decode(reader.samples(in: start..<recorded) + silence)
        return (canFinish ? transcript : GrowingTranscript()).text(tail: tail, sampleCount: sampleCount)
    }

    /// Runs until it is stopped, the file is deleted, or the recording stops growing.
    private func follow() async {
        defer { isFollowing = false }
        var reader: GrowingWAVReader?
        var lastCount = 0
        var idlePolls = 0
        do {
            while idlePolls < maximumIdlePolls {
                try await Task.sleep(for: pollInterval)
                guard FileManager.default.fileExists(atPath: url.path) else { return }
                reader = reader ?? GrowingWAVReader(url: url)
                let count = try reader?.sampleCount() ?? 0
                idlePolls = count == lastCount ? idlePolls + 1 : 0
                lastCount = count
                if let reader, transcript.isPassDue(sampleCount: count) {
                    try await runPass(reader: reader, sampleCount: count)
                }
            }
        } catch is CancellationError {
            return
        } catch {
            // What was settled so far stays valid. The final decode covers the rest.
            Self.logger.error("Transcribing ahead stopped: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func runPass(reader: GrowingWAVReader, sampleCount: Int) async throws {
        let samples = try reader.samples(in: transcript.tailStart(sampleCount: sampleCount)..<sampleCount)
        let tail = try await decode(samples)
        transcript.settle(tail: tail, sampleCount: sampleCount)
        passes += 1
    }
}
