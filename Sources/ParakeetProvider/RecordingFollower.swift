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
        task?.cancel()
        await task?.value
        Self.logger.notice(
            "Transcribed ahead: passes=\(self.passes, privacy: .public) settled=\(self.transcript.cut, privacy: .public)s"
        )
        return transcript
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
        let samples = try reader.samples(in: transcript.tailStart(sampleCount: sampleCount) ..< sampleCount)
        let tail = try await decode(samples)
        transcript.settle(tail: tail, sampleCount: sampleCount)
        passes += 1
    }
}
