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
    private var transcript = GrowingTranscript()
    private var passes = 0
    private var task: Task<Void, Never>?
    private(set) var isFollowing = false
    private var headStart: Task<String, Error>?
    /// How much of the recording the head start covers.
    private var headStartSampleCount: Int?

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
        headStart?.cancel()
        _ = await headStart?.result
        task?.cancel()
        await task?.value
        Self.logger.notice(
            "Transcribed ahead: passes=\(self.passes, privacy: .public) settled=\(self.transcript.cut, privacy: .public)s"
        )
        return transcript
    }

    /// Transcribes everything recorded so far as if the recording ended here.
    func recordingIsEnding() {
        guard headStart == nil else { return }
        task?.cancel()
        headStart = Task { try await transcribeToHere() }
    }

    /// The transcript made by `recordingIsEnding()`, or nil if `recording` has more than silence after
    /// that point or the transcript failed. `recording` is the finished recording.
    func textIfOnlySilenceFollowed(in recording: [Float]) async -> String? {
        guard
            let headStart,
            let headStartSampleCount,
            TrailingSilence.isSilent(recording, from: headStartSampleCount),
            let text = try? await headStart.value,
            !text.isEmpty
        else {
            return nil
        }
        Self.logger.notice("Used the transcript started at the stop")
        return text
    }

    private func transcribeToHere() async throws -> String {
        await task?.value
        guard let reader = GrowingWAVReader(url: url) else { throw CocoaError(.fileReadCorruptFile) }
        let recorded = try reader.sampleCount()
        headStartSampleCount = recorded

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
