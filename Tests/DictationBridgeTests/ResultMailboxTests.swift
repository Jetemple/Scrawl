import DictationBridge
import XCTest

final class ResultMailboxTests: XCTestCase {
    private var directory: URL!
    private let now = Date(timeIntervalSinceReferenceDate: 50000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ResultMailboxTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func result(_ id: UUID, text: String = "hello", age: TimeInterval = 0) -> DictationResult {
        DictationResult(requestID: id, text: text, errorMessage: nil, createdAt: now.addingTimeInterval(-age))
    }

    func testResultIsConsumedExactlyOnce() throws {
        let mailbox = ResultMailbox(directory: directory)
        let id = UUID()
        try mailbox.deposit(result(id))

        XCTAssertEqual(mailbox.consume(requestID: id, now: now)?.text, "hello")
        XCTAssertNil(mailbox.consume(requestID: id, now: now))
    }

    func testResultForAnotherRequestIsLeftInPlace() throws {
        let mailbox = ResultMailbox(directory: directory)
        let id = UUID()
        try mailbox.deposit(result(id))

        XCTAssertNil(mailbox.consume(requestID: UUID(), now: now))
        XCTAssertEqual(mailbox.consume(requestID: id, now: now)?.requestID, id)
    }

    func testExpiredResultIsDiscarded() throws {
        let mailbox = ResultMailbox(directory: directory)
        let id = UUID()
        try mailbox.deposit(result(id, age: 31))

        XCTAssertNil(mailbox.consume(requestID: id, now: now))
        XCTAssertNil(
            mailbox.consume(requestID: id, now: now.addingTimeInterval(-31)),
            "an expired result is deleted, not just skipped"
        )
    }

    func testResultAtMaxAgeIsStillDelivered() throws {
        let mailbox = ResultMailbox(directory: directory)
        let id = UUID()
        try mailbox.deposit(result(id, age: 30))

        XCTAssertNotNil(mailbox.consume(requestID: id, now: now))
    }

    func testNewDepositReplacesTheOldOne() throws {
        let mailbox = ResultMailbox(directory: directory)
        let first = UUID()
        let second = UUID()
        try mailbox.deposit(result(first, text: "first"))
        try mailbox.deposit(result(second, text: "second"))

        XCTAssertNil(mailbox.consume(requestID: first, now: now))
        XCTAssertEqual(mailbox.consume(requestID: second, now: now)?.text, "second")
    }
}
