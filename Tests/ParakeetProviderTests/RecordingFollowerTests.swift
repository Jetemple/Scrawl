import AVFoundation
import os
@testable import ParakeetProvider
import XCTest

final class RecordingFollowerTests: XCTestCase {
    private var url: URL!

    override func setUpWithError() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "follower-\(UUID().uuidString).wav")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: url)
    }

    func testReadsTheSameSamplesAsTheFinishedFileWhileItIsStillOpen() throws {
        let clip = try XCTUnwrap(Bundle.module.url(forResource: "clip5", withExtension: "wav"))
        let expected = try readAll(clip)
        let writer = try openWriter()
        try write(expected, with: writer)

        let reader = try XCTUnwrap(GrowingWAVReader(url: url))
        let available = try reader.sampleCount()
        XCTAssertGreaterThan(available, 16000)
        XCTAssertLessThanOrEqual(available, expected.count)
        XCTAssertEqual(try reader.samples(in: 8000..<available), Array(expected[8000..<available]))
        withExtendedLifetime(writer) {}
    }

    func testRejectsMissingUnfinishedAndForeignFiles() throws {
        XCTAssertNil(GrowingWAVReader(url: url))
        try Data("RIFF".utf8).write(to: url)
        XCTAssertNil(GrowingWAVReader(url: url))
        _ = try openWriter(sampleRate: 48000)
        XCTAssertNil(GrowingWAVReader(url: url))
    }

    func testSettlesTextWhileTheRecordingGrows() async throws {
        try writeWAV(seconds: 11)
        let follower = RecordingFollower(url: url, pollInterval: .milliseconds(5)) { samples in
            XCTAssertEqual(samples.count, 11 * 16000)
            return [SpokenToken(text: " One", start: 1), SpokenToken(text: " two", start: 9), SpokenToken(text: " three", start: 9.2)]
        }
        await follower.start()
        try await Task.sleep(for: .milliseconds(100))

        let transcript = await follower.stop()
        XCTAssertEqual(transcript.cut, 5, accuracy: 0.001)
    }

    func testAFailedPassSettlesNothing() async throws {
        try writeWAV(seconds: 11)
        let follower = RecordingFollower(url: url, pollInterval: .milliseconds(5)) { _ in
            throw CocoaError(.featureUnsupported)
        }
        await follower.start()
        try await Task.sleep(for: .milliseconds(100))

        let transcript = await follower.stop()
        XCTAssertFalse(transcript.canFinish(sampleCount: 60 * 16000))
    }

    func testStopsPollingWhenTheFileIsDeletedOrStopsGrowing() async throws {
        try writeWAV(seconds: 1)
        for deletesFile in [false, true] {
            let follower = RecordingFollower(url: url, pollInterval: .milliseconds(5), maximumIdlePolls: 5) { _ in [] }
            await follower.start()
            if deletesFile {
                try FileManager.default.removeItem(at: url)
            }
            try await Task.sleep(for: .milliseconds(200))
            let isFollowing = await follower.isFollowing
            XCTAssertFalse(isFollowing)
        }
    }

    // MARK: - Starting at the stop

    /// One second of speech with pauses at the start of a recording, then room noise.
    private func recording(seconds: Double) -> [Float] {
        (0..<Int(seconds * 16000)).map { $0 < 16000 && $0 / 1600 % 2 == 0 ? 0.05 : 0.001 }
    }

    func testTheTranscriptStartedAtTheStopIsUsedWhenOnlySilenceFollows() async throws {
        let recorded = recording(seconds: 2)
        try write(recorded, with: openWriter())
        let follower = RecordingFollower(url: url) { samples in
            XCTAssertEqual(samples.count, 32000 + TrailingSilence.paddingSamples)
            XCTAssertTrue(samples.suffix(TrailingSilence.paddingSamples).allSatisfy { $0 == 0 })
            return [SpokenToken(text: " Ship", start: 0.1), SpokenToken(text: " it.", start: 0.5)]
        }
        await follower.start()
        await follower.recordingIsEnding()
        try await Task.sleep(for: .milliseconds(50))

        let text = await follower.textIfOnlySilenceFollowed(in: recording(seconds: 2.3))
        XCTAssertEqual(text, "Ship it.")
    }

    func testTheTranscriptStartedAtTheStopIsDroppedWhenMoreWasSaid() async throws {
        try write(recording(seconds: 2), with: openWriter())
        let follower = RecordingFollower(url: url) { _ in [SpokenToken(text: " Ship", start: 0.1)] }
        await follower.recordingIsEnding()
        try await Task.sleep(for: .milliseconds(50))

        let more = recording(seconds: 2) + [Float](repeating: 0.05, count: 3200)
        let text = await follower.textIfOnlySilenceFollowed(in: more)
        XCTAssertNil(text)
    }

    func testAWordFinishedAfterTheStopIsTranscribedAgainBeforeTheRecordingEnds() async throws {
        let writer = try openWriter()
        try write(recording(seconds: 2), with: writer)
        let follower = RecordingFollower(url: url) { samples in
            [SpokenToken(text: samples.count > 33600 + TrailingSilence.paddingSamples ? " Ship it." : " Ship", start: 0.1)]
        }
        await follower.recordingIsEnding()
        try await Task.sleep(for: .milliseconds(50))
        let ending = [Float](repeating: 0.05, count: 1600) + [Float](repeating: 0, count: 1600)
        try write(ending, with: writer)
        try await Task.sleep(for: .milliseconds(100))

        let finished = recording(seconds: 2) + ending + [Float](repeating: 0, count: 1600)
        let text = await follower.textIfOnlySilenceFollowed(in: finished)
        XCTAssertEqual(text, "Ship it.")
    }

    func testAWordStillBeingSaidIsNotTranscribedUntilItEnds() async throws {
        let decodes = OSAllocatedUnfairLock(initialState: 0)
        let writer = try openWriter()
        try write(recording(seconds: 2), with: writer)
        let follower = RecordingFollower(url: url) { _ in
            decodes.withLock { $0 += 1 }
            return [SpokenToken(text: " Ship", start: 0.1)]
        }
        await follower.recordingIsEnding()
        try await Task.sleep(for: .milliseconds(50))
        try write([Float](repeating: 0.05, count: 3200), with: writer)
        try await Task.sleep(for: .milliseconds(100))

        let finished = recording(seconds: 2) + [Float](repeating: 0.05, count: 3200)
        let text = await follower.textIfOnlySilenceFollowed(in: finished)
        XCTAssertNil(text)
        XCTAssertEqual(decodes.withLock { $0 }, 1)
    }

    // MARK: - Music or noise in the room

    /// Never quiet: the music between the words is louder than anything that counts as silence.
    private func music(seconds: Double) -> [Float] {
        (0..<Int(seconds * 16000)).map { $0 / 1600 % 2 == 0 ? 0.05 : 0.02 }
    }

    /// Follows a recording with music in it past a stop at 2 s. `decode` gets the number of recorded samples.
    private func stopWithMusic(
        lastWordEnd: Double? = 2.1,
        decode: @escaping @Sendable (Int) throws -> String
    ) async throws -> (ended: Bool, text: String?) {
        let writer = try openWriter()
        try write(music(seconds: 2), with: writer)
        let follower = RecordingFollower(url: url) { samples in
            try [SpokenToken(text: decode(samples.count - TrailingSilence.paddingSamples), start: 0.1, end: lastWordEnd)]
        }
        await follower.recordingIsEnding()
        try await Task.sleep(for: .milliseconds(50))
        try write(music(seconds: 0.2), with: writer)
        let ended = await follower.speechHasEnded()
        return await (ended, follower.textIfOnlySilenceFollowed(in: music(seconds: 2.3)))
    }

    func testTheSameWordsTwiceEndTheRecordingWhileMusicPlays() async throws {
        let result = try await stopWithMusic { $0 > 32000 ? " Ship it." : " ship it" }
        XCTAssertTrue(result.ended)
        XCTAssertEqual(result.text, "Ship it.")
    }

    func testAnotherWordWhileMusicPlaysKeepsTheRecordingGoing() async throws {
        let result = try await stopWithMusic { $0 > 32000 ? " Ship it now." : " Ship it." }
        XCTAssertFalse(result.ended)
        XCTAssertNil(result.text)
    }

    /// Something was heard for a while after the last word: it may be a word that was not understood yet.
    func testUnexplainedSoundWhileMusicPlaysKeepsTheRecordingGoing() async throws {
        for lastWordEnd in [1.5, nil] {
            let result = try await stopWithMusic(lastWordEnd: lastWordEnd) { _ in " Ship it." }
            XCTAssertFalse(result.ended)
            XCTAssertNil(result.text)
        }
    }

    func testAFailedOrEmptyTranscriptWhileMusicPlaysProvesNothing() async throws {
        let empty = try await stopWithMusic { _ in "" }
        XCTAssertFalse(empty.ended)
        XCTAssertNil(empty.text)
        let failed = try await stopWithMusic { count in
            if count > 32000 {
                throw CocoaError(.featureUnsupported)
            }
            return " Ship it."
        }
        XCTAssertFalse(failed.ended)
        XCTAssertNil(failed.text)
    }

    /// A second transcript would end long after the microphone closed.
    func testASlowTranscriptIsNotRepeatedWhileMusicPlays() async throws {
        let decodes = OSAllocatedUnfairLock(initialState: 0)
        let result = try await stopWithMusic { _ in
            decodes.withLock { $0 += 1 }
            Thread.sleep(forTimeInterval: 0.25)
            return " Ship it."
        }
        XCTAssertFalse(result.ended)
        XCTAssertNil(result.text)
        XCTAssertEqual(decodes.withLock { $0 }, 1)
    }

    /// Long recordings with music: the final decode must not wait for a transcript that nobody will use.
    func testASlowTranscriptDoesNotHoldUpTheFinishWhileMusicPlays() async throws {
        try write(music(seconds: 2), with: openWriter())
        let follower = RecordingFollower(url: url) { _ in
            try await Task.sleep(for: .seconds(5))
            return []
        }
        await follower.recordingIsEnding()
        try await Task.sleep(for: .milliseconds(50))
        let clock = ContinuousClock()
        let closedAt = clock.now
        let text = await follower.textIfOnlySilenceFollowed(in: music(seconds: 2.3))
        XCTAssertNil(text)
        _ = await follower.stop()
        XCTAssertLessThan(closedAt.duration(to: clock.now), .seconds(1))
    }

    /// The recording may be thrown away without ever being transcribed.
    func testWaitingForTheLastWordGivesUpWhenNothingMoreIsRecorded() async throws {
        for recorded in [music(seconds: 2), recording(seconds: 2)] {
            try write(recorded, with: openWriter())
            let follower = RecordingFollower(url: url) { _ in [SpokenToken(text: " Ship", start: 0.1)] }
            await follower.recordingIsEnding()
            let ended = await follower.speechHasEnded()
            XCTAssertFalse(ended)
        }
    }

    func testAFailedOrEmptyTranscriptAtTheStopIsNotUsed() async throws {
        try write(recording(seconds: 2), with: openWriter())
        for fails in [true, false] {
            let follower = RecordingFollower(url: url) { _ in
                if fails {
                    throw CocoaError(.featureUnsupported)
                }
                return []
            }
            await follower.recordingIsEnding()
            try await Task.sleep(for: .milliseconds(50))
            let text = await follower.textIfOnlySilenceFollowed(in: recording(seconds: 2.3))
            XCTAssertNil(text)
        }
    }

    func testWithoutAStopThereIsNoTranscriptToUse() async throws {
        try write(recording(seconds: 2), with: openWriter())
        let follower = RecordingFollower(url: url) { _ in [SpokenToken(text: " Ship", start: 0.1)] }
        await follower.start()
        let text = await follower.textIfOnlySilenceFollowed(in: recording(seconds: 2.3))
        XCTAssertNil(text)
        _ = await follower.stop()
    }

    /// What was settled while talking is not transcribed again at the stop.
    func testTheTranscriptAtTheStopContinuesFromTheSettledText() async throws {
        let recorded = recording(seconds: 20)
        let writer = try openWriter()
        try write(Array(recorded[..<(11 * 16000)]), with: writer)
        let follower = RecordingFollower(url: url, pollInterval: .milliseconds(5)) { samples in
            if samples.count == 11 * 16000 {
                return [SpokenToken(text: " One", start: 1), SpokenToken(text: " two", start: 9), SpokenToken(text: " three", start: 9.2)]
            }
            // "One" was settled at the 5 s mark, so this starts 2 s before that.
            XCTAssertEqual(samples.count, 17 * 16000 + TrailingSilence.paddingSamples)
            return [SpokenToken(text: " two", start: 6), SpokenToken(text: " three", start: 6.2)]
        }
        await follower.start()
        try await Task.sleep(for: .milliseconds(100))
        try write(Array(recorded[(11 * 16000)...]), with: writer)
        await follower.recordingIsEnding()
        try await Task.sleep(for: .milliseconds(100))

        let text = await follower.textIfOnlySilenceFollowed(in: recorded)
        XCTAssertEqual(text, "One two three")
    }

    private func openWriter(sampleRate: Double = 16000) throws -> AVAudioFile {
        try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
    }

    private func writeWAV(seconds: Int) throws {
        try write([Float](repeating: 0, count: seconds * 16000), with: openWriter())
    }

    private func write(_ samples: [Float], with writer: AVAudioFile) throws {
        let count = AVAudioFrameCount(samples.count)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: count))
        buffer.frameLength = count
        try XCTUnwrap(buffer.floatChannelData)[0].update(from: samples, count: samples.count)
        try writer.write(from: buffer)
    }

    private func readAll(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let count = AVAudioFrameCount(file.length)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count))
        try file.read(into: buffer)
        return try Array(UnsafeBufferPointer(start: XCTUnwrap(buffer.floatChannelData)[0], count: Int(buffer.frameLength)))
    }
}
