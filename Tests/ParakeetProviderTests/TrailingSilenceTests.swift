@testable import ParakeetProvider
import XCTest

final class TrailingSilenceTests: XCTestCase {
    private let start = 32000

    /// Two seconds of speech with pauses, then `ending`.
    private func recording(room: Float = 0.001, ending: [Float]) -> [Float] {
        (0..<start).map { $0 / 3200 % 3 == 0 ? room : 0.05 } + ending
    }

    private func constant(_ level: Float, seconds: Double) -> [Float] {
        [Float](repeating: level, count: Int(seconds * 16000))
    }

    func testRoomNoiseAfterTheStopIsSilence() {
        XCTAssertTrue(TrailingSilence.isSilent(recording(ending: constant(0.001, seconds: 0.2)), from: start))
    }

    func testNothingAfterTheStopIsSilence() {
        XCTAssertTrue(TrailingSilence.isSilent(recording(ending: []), from: start))
    }

    func testAShortSoundAfterTheStopIsNotSilence() {
        let ending = constant(0.001, seconds: 0.1) + constant(0.02, seconds: 0.02) + constant(0.001, seconds: 0.1)
        XCTAssertFalse(TrailingSilence.isSilent(recording(ending: ending), from: start))
    }

    func testAnUnevenLastPieceIsStillChecked() {
        let ending = constant(0.001, seconds: 0.02) + [Float](repeating: 0.05, count: 7)
        XCTAssertFalse(TrailingSilence.isSilent(recording(ending: ending), from: start))
    }

    func testARoomAsLoudAsSpeechIsNeverSilent() {
        XCTAssertFalse(TrailingSilence.isSilent(recording(room: 0.02, ending: constant(0.02, seconds: 0.2)), from: start))
    }

    func testTooLittleAudioToKnowTheRoomIsNeverSilent() {
        XCTAssertFalse(TrailingSilence.isSilent(constant(0.001, seconds: 0.6), from: 7000))
    }

    func testARecordingShorterThanTheTranscribedPartIsNotTrusted() {
        XCTAssertFalse(TrailingSilence.isSilent(constant(0.001, seconds: 1), from: 16001))
    }
}
