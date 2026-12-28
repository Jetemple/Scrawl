@testable import AppUI
import AVFoundation
import TranscriptionCore
import XCTest

final class FailedRecordingStoreTests: XCTestCase {
    private var folder: URL!
    private var store: FailedRecordingStore!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "failed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = FailedRecordingStore(directory: folder.appending(path: "Failed Recordings"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testNothingIsKeptAtFirst() {
        XCTAssertEqual(store.recordings(), [])
    }

    func testKeepingMovesTheRecordingOutOfReachOfTheLaunchSweep() throws {
        let audio = try writeSilentRecording(in: folder, seconds: 2)

        try store.keep(audio)
        TempFileSweeper.sweep(directory: folder)

        XCTAssertFalse(FileManager.default.fileExists(atPath: audio.path))
        let kept = try XCTUnwrap(store.recordings().first)
        XCTAssertEqual(kept.url.lastPathComponent, audio.lastPathComponent)
        XCTAssertEqual(try XCTUnwrap(kept.duration), 2, accuracy: 0.01)
    }

    func testKeepingARecordingThatIsAlreadyKeptLeavesItAlone() throws {
        try store.keep(writeSilentRecording(in: folder))
        let kept = try XCTUnwrap(store.recordings().first)

        try store.keep(kept.url)

        XCTAssertEqual(store.recordings(), [kept])
    }

    func testRecordingsAreListedNewestFirstAndOtherFilesIgnored() throws {
        let older = try writeSilentRecording(in: folder)
        let newer = try writeSilentRecording(in: folder)
        try setModified(older, secondsAgo: 60)
        try setModified(newer, secondsAgo: 10)
        try store.keep(older)
        try store.keep(newer)
        try Data().write(to: store.directory.appending(path: ".DS_Store"))

        XCTAssertEqual(
            store.recordings().map(\.url.lastPathComponent),
            [newer.lastPathComponent, older.lastPathComponent]
        )
    }

    func testAnUnreadableRecordingIsStillListed() throws {
        let broken = folder.appending(path: "scrawl-audio-broken.wav")
        try Data("not audio".utf8).write(to: broken)

        try store.keep(broken)

        XCTAssertEqual(store.recordings().count, 1)
        XCTAssertNil(store.recordings().first?.duration)
    }

    func testDeletingAllLeavesNothing() throws {
        try store.keep(writeSilentRecording(in: folder))
        try store.keep(writeSilentRecording(in: folder))

        try store.deleteAll()

        XCTAssertEqual(store.recordings(), [])
    }

    func testOnlyErrorsAboutMissingSpeechMeanNoSpeech() {
        XCTAssertTrue(TranscriptionError.noSpeechDetected.meansNoSpeech)
        XCTAssertTrue(TranscriptionError.executionFailed("[BLANK_AUDIO]").meansNoSpeech)
        XCTAssertTrue(TranscriptionError.executionFailed("whisper returned an empty transcript").meansNoSpeech)
        XCTAssertFalse(TranscriptionError.executionFailed("whisper.cpp failed without output").meansNoSpeech)
        XCTAssertFalse(TranscriptionError.timedOut(seconds: 60).meansNoSpeech)
        XCTAssertFalse(TranscriptionError.providerUnavailable.meansNoSpeech)
        XCTAssertFalse(TranscriptionError.modelMissing("ggml-small.en").meansNoSpeech)
    }

    private func setModified(_ url: URL, secondsAgo: TimeInterval) throws {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -secondsAgo)], ofItemAtPath: url.path)
    }
}

/// A recording like the ones Scrawl makes: 16 kHz, mono, 16-bit.
func writeSilentRecording(in folder: URL, seconds: Double = 1) throws -> URL {
    let url = folder.appending(path: "scrawl-audio-\(UUID().uuidString).wav")
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 16000,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
    ]
    let file = try AVAudioFile(forWriting: url, settings: settings)
    let frames = AVAudioFrameCount(seconds * 16000)
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
    buffer.frameLength = frames
    try file.write(from: buffer)
    return url
}
