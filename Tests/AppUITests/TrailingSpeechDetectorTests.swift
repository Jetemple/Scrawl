@testable import AppUI
import XCTest

final class TrailingSpeechDetectorTests: XCTestCase {
    private static let room: Float = -60
    private static let speech: Float = -25

    /// Two seconds of recording with pauses, ending in `tail` (one level per 40 ms reading), then
    /// a stop. Returns how long after the stop the microphone would close, or nil if only the end
    /// of the grace window closes it.
    private func wait(
        room: Float = room,
        lastReadings tail: [Float],
        afterStop: [Float],
        leadIn: Int = 50
    ) -> TimeInterval? {
        var detector = TrailingSpeechDetector()
        var time: TimeInterval = 100
        for index in 0..<leadIn {
            detector.add(decibels: index % 3 == 0 ? room : Self.speech, at: time)
            time += 0.04
        }
        for level in tail {
            detector.add(decibels: level, at: time)
            time += 0.04
        }
        let stop = time - 0.04
        detector.stopRequested(at: stop)
        for level in afterStop {
            detector.add(decibels: level, at: time)
            if detector.hasGoneQuiet(at: time) {
                return time - stop
            }
            time += 0.04
        }
        return nil
    }

    private func quiet(_ count: Int, room: Float = room) -> [Float] {
        Array(repeating: room, count: count)
    }

    func testAlreadyQuietClosesOnceEverythingBeforeTheStopIsHeard() throws {
        let wait = try XCTUnwrap(wait(lastReadings: quiet(10), afterStop: quiet(7)))
        XCTAssertEqual(wait, 0.04, accuracy: 0.001)
    }

    /// Releasing the key on the last word: the level must stay down for the whole quiet period.
    func testSpeechRightUpToTheStopWaitsForTheQuietPeriod() throws {
        let wait = try XCTUnwrap(wait(lastReadings: [Self.speech], afterStop: quiet(7)))
        XCTAssertGreaterThanOrEqual(wait, TrailingSpeechDetector.requiredQuiet - 0.001)
    }

    func testSpeechAfterTheStopKeepsTheMicrophoneOpen() {
        XCTAssertNil(wait(lastReadings: quiet(1), afterStop: Array(repeating: Self.speech, count: 7)))
    }

    func testWordStartingJustBeforeTheStopIsHeardToItsEnd() throws {
        let lastWord = [Self.speech, Self.speech] + quiet(4)
        let wait = try XCTUnwrap(wait(lastReadings: quiet(10) + [Self.speech], afterStop: lastWord))
        XCTAssertEqual(wait, 0.2, accuracy: 0.001)
    }

    func testWordStartingAfterTheStopIsNotWaitedFor() throws {
        let afterStop = quiet(1) + [Self.speech, Self.speech] + quiet(4)
        let wait = try XCTUnwrap(wait(lastReadings: quiet(10), afterStop: afterStop))
        XCTAssertEqual(wait, 0.04, accuracy: 0.001)
    }

    func testSteadyBackgroundNoiseStillCountsAsQuiet() {
        let fan: Float = -52
        XCTAssertNotNil(wait(room: fan, lastReadings: quiet(10, room: fan), afterStop: quiet(7, room: fan)))
    }

    /// The background is as loud as quiet speech, so silence cannot be told apart from it.
    func testLoudRoomKeepsTheFullGraceWindow() {
        let cafe: Float = -38
        XCTAssertNil(wait(room: cafe, lastReadings: quiet(10, room: cafe), afterStop: quiet(7, room: cafe)))
    }

    func testRecordingTooShortToKnowTheBackgroundKeepsTheFullGraceWindow() {
        XCTAssertNil(wait(lastReadings: quiet(5), afterStop: quiet(7), leadIn: 3))
    }

    func testMissedReadingsAreNotTakenForQuiet() {
        var detector = TrailingSpeechDetector()
        for index in 0..<50 {
            detector.add(decibels: Self.room, at: Double(index) * 0.04)
        }
        detector.stopRequested(at: 2)
        detector.add(decibels: Self.room, at: 2.25)
        XCTAssertFalse(detector.hasGoneQuiet(at: 2.25))
    }

    /// Audio reaches the app late. The wait is counted in audio, so a stop is never judged on sound from before it.
    func testAudioThatArrivesLateKeepsTheMicrophoneOpenLonger() throws {
        var detector = TrailingSpeechDetector()
        for index in 1...100 {
            detector.add(decibels: Self.room, at: Double(index) * 0.02)
        }
        detector.stopRequested(at: 2.06)
        XCTAssertFalse(try detector.hasGoneQuiet(at: XCTUnwrap(detector.heardUntil)))
        for index in 101...109 {
            detector.add(decibels: Self.room, at: Double(index) * 0.02)
        }
        XCTAssertTrue(try detector.hasGoneQuiet(at: XCTUnwrap(detector.heardUntil)))
    }

    func testReportsTheSoundThatKeptTheMicrophoneOpen() throws {
        var detector = TrailingSpeechDetector()
        for index in 1...100 {
            detector.add(decibels: Self.room, at: Double(index) * 0.02)
        }
        XCTAssertNil(detector.soundAfterStop)
        detector.stopRequested(at: 2)
        detector.add(decibels: Self.room, at: 2.02)
        XCTAssertNil(try XCTUnwrap(detector.soundAfterStop).lastSound)
        detector.add(decibels: -40, at: 2.04)
        detector.add(decibels: Self.room, at: 2.06)

        let sound = try XCTUnwrap(detector.soundAfterStop)
        XCTAssertEqual(sound.quietDecibels, -50)
        XCTAssertEqual(sound.loudestDecibels, -40)
        XCTAssertEqual(try XCTUnwrap(sound.lastSound), 0.04, accuracy: 0.001)
    }

    func testNeverQuietBeforeAStopIsRequested() {
        var detector = TrailingSpeechDetector()
        for index in 0..<50 {
            detector.add(decibels: Self.room, at: Double(index) * 0.04)
        }
        XCTAssertFalse(detector.hasGoneQuiet(at: 2))
    }
}
