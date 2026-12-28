@testable import ParakeetProvider
import XCTest

final class SecondTryTests: XCTestCase {
    private struct Busy: Error, Equatable {
        let attempt: Int
    }

    func testWorkThatSucceedsRunsOnce() async throws {
        var attempts = 0
        let result = try await tryingTwice {
            attempts += 1
            return "text"
        } beforeSecondTry: { _ in
            XCTFail("There is no second try after a success")
        }

        XCTAssertEqual(result, "text")
        XCTAssertEqual(attempts, 1)
    }

    func testOneFailureIsFollowedByASecondTry() async throws {
        var attempts = 0
        var reported: [Busy?] = []
        let result = try await tryingTwice {
            attempts += 1
            if attempts == 1 {
                throw Busy(attempt: attempts)
            }
            return "text"
        } beforeSecondTry: { error in
            reported.append(error as? Busy)
        }

        XCTAssertEqual(result, "text")
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(reported, [Busy(attempt: 1)])
    }

    func testASecondFailureIsTheOneThrown() async {
        var attempts = 0
        do {
            try await tryingTwice {
                attempts += 1
                throw Busy(attempt: attempts)
            } beforeSecondTry: { _ in }
            XCTFail("Expected the second failure")
        } catch {
            XCTAssertEqual(error as? Busy, Busy(attempt: 2))
        }
        XCTAssertEqual(attempts, 2)
    }

    func testCancelledWorkIsNotRepeated() async {
        var attempts = 0
        do {
            try await tryingTwice {
                attempts += 1
                throw CancellationError()
            } beforeSecondTry: { _ in
                XCTFail("Cancelled work must not be repeated")
            }
            XCTFail("Expected the cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(attempts, 1)
    }
}
