import AVFoundation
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
