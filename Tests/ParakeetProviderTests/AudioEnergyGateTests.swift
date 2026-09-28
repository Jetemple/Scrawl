import Foundation
import ParakeetProvider
import TranscriptionCore
import XCTest

final class AudioEnergyGateTests: XCTestCase {
    private func sine(amplitude: Float, cycles: Int = 440, count: Int = 16000) -> [Float] {
        (0..<count).map { i in
            amplitude * sin(2 * Float.pi * Float(cycles) * Float(i) / Float(count))
        }
    }

    func testEmptySamplesAreSilent() {
        XCTAssertTrue(AudioEnergyGate.isSilent([]))
    }

    func testDigitalSilenceIsSilent() {
        XCTAssertTrue(AudioEnergyGate.isSilent(Array(repeating: 0, count: 16000)))
    }

    func testQuietRoomToneIsSilent() {
        XCTAssertTrue(AudioEnergyGate.isSilent(sine(amplitude: 0.005)))
    }

    func testThresholdItselfIsSilent() {
        XCTAssertTrue(AudioEnergyGate.isSilent([AudioEnergyGate.silencePeakThreshold * 0.99]))
    }

    func testQuietSpeechIsNotSilent() {
        XCTAssertFalse(AudioEnergyGate.isSilent(sine(amplitude: 0.05)))
    }

    func testSingleLoudBlipIsNotSilent() {
        // Peak, not average: any momentary speech keeps the clip. A click on an otherwise
        // silent clip just means the model runs, same as before the gate.
        XCTAssertFalse(AudioEnergyGate.isSilent([0, 0, 0.5, 0, 0]))
    }

    func testThresholdIsMinus40dBFS() {
        XCTAssertEqual(AudioEnergyGate.silencePeakThreshold, 0.01, accuracy: 0.0001)
    }

    #if arch(arm64)
        func testSilentFileThrowsNoSpeechWithoutReachingTheModel() async throws {
            let audioURL = try XCTUnwrap(Bundle.module.url(forResource: "silence1", withExtension: "wav"))
            let provider = ParakeetTranscriptionProvider()

            do {
                _ = try await provider.transcribe(
                    TranscriptionRequest(audioFileURL: audioURL, modelID: TranscriptionModelID.parakeetV3)
                )
                XCTFail("silent audio must throw noSpeechDetected")
            } catch TranscriptionError.noSpeechDetected {
                // Expected: the gate fires before the model loads.
            }
        }
    #endif
}
