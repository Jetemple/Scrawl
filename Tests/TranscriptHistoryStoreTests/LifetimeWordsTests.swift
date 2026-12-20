import TranscriptHistoryStore
import XCTest

final class LifetimeWordsTests: XCTestCase {
    func testEmptyStartsAtZero() {
        XCTAssertEqual(LifetimeWords().total, 0)
    }

    func testSeedsFromRetainedRecords() {
        let words = LifetimeWords(seedingFrom: [record("one two"), record("three")])
        XCTAssertEqual(words.total, 3)
    }

    func testAddAccumulates() {
        var words = LifetimeWords()
        words.add(record("Hey, are you free tomorrow?"))
        words.add(record("ok"))
        XCTAssertEqual(words.total, 6)
    }

    func testRestoresPersistedTotal() {
        XCTAssertEqual(LifetimeWords(total: 8882).total, 8882)
    }

    private func record(_ text: String) -> TranscriptRecord {
        TranscriptRecord(id: UUID(), createdAt: Date(), text: text)
    }
}
