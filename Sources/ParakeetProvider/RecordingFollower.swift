import Foundation
import os

/// Transcribes a recording while it is still being written, so only the end is left when it stops.
actor RecordingFollower {
    typealias Decode = @Sendable ([Float]) async throws -> [SpokenToken]

    private struct Ending {
        let sampleCount: Int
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
    private let latestSecondTranscript: Duration
    private var transcript = GrowingTranscript()
    private var passes = 0
    private var task: Task<Void, Never>?
    private(set) var isFollowing = false
    /// The latest transcript of the whole recording so far, and how much of the recording it covers.
    private var headStart: (sampleCount: Int, ending: Task<Ending, Error>)?
    private var ending: Task<Void, Never>?
    /// Set once two transcripts in a row have the same words, although the second has more of the ending in it.
    private var wordsHaveEnded = false
    /// Set once waiting longer would not bring in more of the last word, although music or noise hides whether it is over.
    private var endingIsHeard = false
    private var endingPolls = 0
    private var lastFinished: Ending?

    init(
        url: URL,
        pollInterval: Duration = .milliseconds(40),
        maximumIdlePolls: Int = 250,
        latestSecondTranscript: Duration = .milliseconds(180),
        decode: @escaping Decode
    ) {
        self.url = url
        self.pollInterval = pollInterval
        self.maximumIdlePolls = maximumIdlePolls
        self.latestSecondTranscript = latestSecondTranscript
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
        let (passes, settled) = (passes, transcript.cut)
        Self.logger.notice("Transcribed ahead: passes=\(passes, privacy: .public) settled=\(settled, privacy: .public)s")
        return transcript
    }

    /// Transcribes everything recorded so far as if the recording ended here, and again whenever a sound
    /// after that has died down, until the recording is finished.
    func recordingIsEnding() {
        guard ending == nil else { return }
        task?.cancel()
        ending = Task { await transcribeEnding() }
    }

    /// Waits for the transcripts made since the stop. True if music or noise hides the silence after the last word,
    /// and either they show that it was already said or it has had enough time.
    func speechHasEnded() async -> Bool {
        await ending?.value
        return wordsHaveEnded || endingIsHeard
    }

    /// The transcript started before the recording finished, or nil if `recording` has more than silence
    /// after it or it failed. `recording` is the finished recording.
    func textIfOnlySilenceFollowed(in recording: [Float]) async -> String? {
        task?.cancel()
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
        let missing = (recording.count - headStart.sampleCount) * 1000 / GrowingTranscript.sampleRate
        Self.logger.notice("Used the transcript made \(missing, privacy: .public)ms before the recording ended")
        return text
    }

    private func transcribeEnding() async {
        await task?.value
        guard
            let reader = GrowingWAVReader(url: url),
            let recorded = try? reader.sampleCount(),
            let samples = try? reader.samples(in: 0..<recorded)
        else {
            return
        }
        let stoppedAt = ContinuousClock.now
        var beforeStop: Ending?
        // Often the speaker was done before the stop, and the transcript made in that pause is already the right one.
        if !isTranscribed(samples) {
            beforeStop = lastFinished
            lastFinished = nil
            startTranscript(reader: reader, upTo: recorded)
        }
        guard let limit = TrailingSilence.limit(after: samples[...]) else { return }
        if TrailingSilence.isHiddenByNoise(limit) {
            await compareWords(with: beforeStop, reader: reader, after: recorded, stoppedAt: stoppedAt, limit: limit)
            guard !wordsHaveEnded else { return }
            let enough = TrailingSilence.noisyEndingSamples
            endingIsHeard = await nextSound(reader: reader, after: recorded, atLeast: enough, limit: limit) != nil
        } else {
            await transcribeAfterEachSound(reader: reader, after: recorded, limit: limit)
        }
    }

    /// Whether the latest transcript covers everything but silence.
    private func isTranscribed(_ recording: [Float]) -> Bool {
        guard let headStart else { return false }
        return TrailingSilence.isSilent(recording, from: headStart.sampleCount)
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

    /// For a room with music or noise, which never sounds quiet: compare the transcript made at the stop with the
    /// one before it, and if that does not settle it, with one more that has some of the ending in it.
    private func compareWords(
        with beforeStop: Ending?,
        reader: GrowingWAVReader,
        after recorded: Int,
        stoppedAt: ContinuousClock.Instant,
        limit: Float
    ) async {
        let minimum = TrailingSilence.lastWordSamples
        while let (count, _) = await nextSound(reader: reader, after: recorded, atLeast: minimum, limit: limit) {
            guard let atStop = lastFinished else { continue }
            if let beforeStop, Self.nothingWasSaid(between: beforeStop, and: atStop) {
                wordsHaveEnded = true
                return
            }
            guard stoppedAt.duration(to: .now) <= latestSecondTranscript else { return }
            startTranscript(reader: reader, upTo: count)
            guard let afterStop = try? await headStart?.ending.value else { return }
            wordsHaveEnded = Self.nothingWasSaid(between: atStop, and: afterStop)
            return
        }
    }

    /// The same words again, with the last one only just over, mean that nothing else was being said.
    private static func nothingWasSaid(between first: Ending, and second: Ending) -> Bool {
        guard
            let lastWordEnd = second.lastWordEnd,
            second.sampleCount - first.sampleCount >= TrailingSilence.lastWordSamples
        else {
            return false
        }
        let unexplained = Double(second.sampleCount) / Double(GrowingTranscript.sampleRate) - lastWordEnd
        return unexplained <= TrailingSilence.longestUnexplainedSeconds && words(in: first.text) == words(in: second.text)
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
            sampleCount: recorded,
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
        var heard = 0
        do {
            while idlePolls < maximumIdlePolls {
                try await Task.sleep(for: pollInterval)
                guard FileManager.default.fileExists(atPath: url.path) else { return }
                reader = reader ?? GrowingWAVReader(url: url)
                let count = try reader?.sampleCount() ?? 0
                idlePolls = count == lastCount ? idlePolls + 1 : 0
                lastCount = count
                guard let reader else { continue }
                if transcript.isPassDue(sampleCount: count) {
                    try await runPass(reader: reader, sampleCount: count)
                }
                if try isEndingPossible(reader: reader, sampleCount: count, since: heard) {
                    startTranscript(reader: reader, upTo: count)
                    _ = await headStart?.ending.result
                    heard = count
                }
            }
        } catch is CancellationError {
            return
        } catch {
            // What was settled so far stays valid. The final decode covers the rest.
            Self.logger.error("Transcribing ahead stopped: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Whether something was said after the first `heard` samples and a stop could come now: it has just gone quiet,
    /// or music or noise hides whether it has.
    private func isEndingPossible(reader: GrowingWAVReader, sampleCount: Int, since heard: Int) throws -> Bool {
        guard sampleCount - heard > TrailingSilence.pauseSamples else { return false }
        let start = max(0, sampleCount - Int(GrowingTranscript.windowSeconds) * GrowingTranscript.sampleRate)
        let recent = try reader.samples(in: start..<sampleCount)
        guard
            let limit = TrailingSilence.limit(after: recent[...]),
            !TrailingSilence.isSilent(recent[max(0, heard - start)...], below: limit)
        else {
            return false
        }
        return TrailingSilence.isSilent(recent.suffix(TrailingSilence.pauseSamples), below: limit)
            || TrailingSilence.isHiddenByNoise(limit) && sampleCount - heard >= TrailingSilence.noisyStepSamples
    }

    private func runPass(reader: GrowingWAVReader, sampleCount: Int) async throws {
        let samples = try reader.samples(in: transcript.tailStart(sampleCount: sampleCount)..<sampleCount)
        let tail = try await decode(samples)
        transcript.settle(tail: tail, sampleCount: sampleCount)
        passes += 1
    }
}
