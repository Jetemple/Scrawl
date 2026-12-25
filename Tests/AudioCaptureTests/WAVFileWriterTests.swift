@testable import AudioCapture
import AVFoundation
import XCTest

final class WAVFileWriterTests: XCTestCase {
    private var url: URL!

    override func setUpWithError() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "writer-\(UUID().uuidString).wav")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: url)
    }

    func testFinishedFileHoldsEveryPieceInOrder() throws {
        let samples = (0..<1600).map { Int16($0 * 20 - 16000) }
        var writer = try WAVFileWriter(url: url, sampleRate: 16000, channels: 1)
        for start in stride(from: 0, to: samples.count, by: 320) {
            try writer.append(data(Array(samples[start..<start + 320])))
        }
        try writer.finish()

        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.fileFormat.sampleRate, 16000)
        XCTAssertEqual(file.fileFormat.channelCount, 1)
        XCTAssertEqual(file.length, 1600)
        XCTAssertEqual(try Data(contentsOf: url).dropFirst(WAVFileWriter.headerBytes), data(samples))
    }

    func testEveryPieceIsOnDiskBeforeTheFileIsFinished() throws {
        var writer = try WAVFileWriter(url: url, sampleRate: 16000, channels: 1)
        XCTAssertEqual(try Data(contentsOf: url).count, WAVFileWriter.headerBytes)
        try writer.append(data([1, 2, 3]))
        XCTAssertEqual(try Data(contentsOf: url).dropFirst(WAVFileWriter.headerBytes), data([1, 2, 3]))
        XCTAssertEqual(writer.audioBytes, 6)
    }

    func testNeverOverwritesAnotherRecording() throws {
        try Data("taken".utf8).write(to: url)
        XCTAssertThrowsError(try WAVFileWriter(url: url, sampleRate: 16000, channels: 1))
        XCTAssertEqual(try Data(contentsOf: url), Data("taken".utf8))
    }

    func testLevelOfAudio() {
        XCTAssertEqual(MicrophoneRecorder.decibels(of: data([Int16](repeating: 0, count: 320))), -160)
        XCTAssertEqual(MicrophoneRecorder.decibels(of: data([Int16](repeating: .min, count: 320))), 0, accuracy: 0.001)
        XCTAssertEqual(MicrophoneRecorder.decibels(of: data([Int16](repeating: 3277, count: 320))), -20, accuracy: 0.01)
        XCTAssertEqual(MicrophoneRecorder.decibels(of: Data()), -160)
    }

    private func data(_ samples: [Int16]) -> Data {
        samples.withUnsafeBytes { Data($0) }
    }
}
