import Foundation
import os

/// Transcribes a recording while it is still being written, so only the end is left when it stops.
actor RecordingFollower {
    typealias Decode = @Sendable ([Float]) async throws -> [SpokenToken]

    private struct Ending {
        let text: String
        let lastWordEnd: Double?
    }

    private static let logger = Logger(subsystem: "com.jetemple.scrawl", category: "Timing")

    nonisolated let url: URL
    private let decode: Decode
    private let pollInterval: Duration
    private let maximumIdlePolls: Int
    private let endingPollInterval = Duration.milliseconds(20)
    /// About a second, well past the longest wait for a last word.
    private let maximumEndingPolls = 50
    /// A second transcript started later than this after the stop would only add to the wait.
    private let latestSecondTranscript = Duration.milliseconds(180)
    private var transcript = GrowingTranscript()
    private var passes = 0
    private var task: Task<Void, Never>?
    private(set) var isFollowing = false
    /// The latest transcript made since the stop was requested, and how much of the recording it covers.
    private var headStart: (sampleCount: Int, ending: Task<Ending, Error>)?
    private var ending: Task<Void, Never>?
    /// Set once a second transcript, with more of the ending in it, has the same words as the first.
    private var wordsHaveEnded = false
    private var endingPolls = 0
    private var lastFinished: Ending?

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
        headStart?.ending.cancel()
        await ending?.value
        _ = await headStart?.ending.result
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

    /// Waits for the transcripts made since the stop. True if they show that the last word was already said,
    /// which is the only way to tell when music or noise hides the silence after it.
    func speechHasEnded() async -> Bool {
        await ending?.value
        return wordsHaveEnded
    }

    /// The transcript started before the recording finished, or nil if `recording` has more than silence
    /// after it or it failed. `recording` is the finished recording.
    func textIfOnlySilenceFollowed(in recording: [Float]) async -> String? {
        ending?.cancel()
        await ending?.value
        guard
            let headStart,
            wordsHaveEnded || TrailingSilence.isSilent(recording, from: headStart.sampleCount),
            let text = try? await headStart.ending.value.text,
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
        let stoppedAt = ContinuousClock.now
        startTranscript(reader: reader, upTo: recorded)

        guard
            let samples = try? reader.samples(in: 0..<recorded),
            let limit = TrailingSilence.limit(after: samples[...])
        else {
            return
        }
        if TrailingSilence.isHiddenByNoise(limit) {
            await compareWords(reader: reader, after: recorded, stoppedAt: stoppedAt, limit: limit)
        } else {
            await transcribeAfterEachSound(reader: reader, after: recorded, limit: limit)
        }
    }

    /// For a quiet room: whatever is heard after the stop may be a last word, so transcribe again once it is over.
    private func transcribeAfterEachSound(reader: GrowingWAVReader, after recorded: Int, limit: Float) async {
        var covered = recorded
        while let (count, added) = await nextSound(reader: reader, after: covered, atLeast: TrailingSilence.pauseSamples, limit: limit) {
            guard TrailingSilence.isSilent(added.suffix(TrailingSilence.pauseSamples), below: limit) else { continue }
            // One decode at a time. The one running now is already out of date, but it cannot be interrupted.
            headStart?.ending.cancel()
            _ = await headStart?.ending.result
            guard !Task.isCancelled else { return }
            startTranscript(reader: reader, upTo: count)
            covered = count
        }
    }

    /// For a room with music or noise, which never sounds quiet: transcribe once more with some of the ending
    /// included. The same words again, with the last one only just over, mean that nothing else was being said.
    private func compareWords(
        reader: GrowingWAVReader,
        after recorded: Int,
        stoppedAt: ContinuousClock.Instant,
        limit: Float
    ) async {
        let minimum = TrailingSilence.lastWordSamples
        while let (count, _) = await nextSound(reader: reader, after: recorded, atLeast: minimum, limit: limit) {
            guard stoppedAt.duration(to: .now) <= latestSecondTranscript else { return }
            guard let first = lastFinished else { continue }
            startTranscript(reader: reader, upTo: count)
            guard let second = try? await headStart?.ending.value, let lastWordEnd = second.lastWordEnd else { return }
            let unexplained = Double(count) / Double(GrowingTranscript.sampleRate) - lastWordEnd
            wordsHaveEnded = unexplained <= TrailingSilence.longestUnexplainedSeconds
                && Self.words(in: first.text) == Self.words(in: second.text)
            return
        }
    }

    /// Waits until at least `minimum` samples that are not all silent follow the first `covered`.
    private func nextSound(
        reader: GrowingWAVReader,
        after covered: Int,
        atLeast minimum: Int,
        limit: Float
    ) async -> (count: Int, added: [Float])? {
        while endingPolls < maximumEndingPolls, await (try? Task.sleep(for: endingPollInterval)) != nil {
            endingPolls += 1
            guard
                let count = try? reader.sampleCount(),
                count - covered >= minimum,
                let added = try? reader.samples(in: covered..<count),
                !TrailingSilence.isSilent(added[...], below: limit)
            else {
                continue
            }
            return (count, added)
        }
        return nil
    }

    private func startTranscript(reader: GrowingWAVReader, upTo count: Int) {
        headStart = (count, Task {
            let ending = try await transcribe(reader: reader, upTo: count)
            lastFinished = ending
            return ending
        })
    }

    /// Punctuation and capitals change with the audio around them, so they do not count.
    private static func words(in text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }

    /// The transcript of the first `recorded` samples, followed by silence.
    private func transcribe(reader: GrowingWAVReader, upTo recorded: Int) async throws -> Ending {
        let sampleCount = recorded + TrailingSilence.paddingSamples
        let canFinish = transcript.canFinish(sampleCount: sampleCount)
        let start = canFinish ? transcript.tailStart(sampleCount: sampleCount) : 0
        let silence = [Float](repeating: 0, count: TrailingSilence.paddingSamples)
        let tail = try await decode(reader.samples(in: start..<recorded) + silence)
        let whole = canFinish ? transcript : GrowingTranscript()
        return Ending(
            text: whole.text(tail: tail, sampleCount: sampleCount),
            lastWordEnd: whole.lastWordEnd(tail: tail, sampleCount: sampleCount)
        )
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
