import DictionaryStore
import XCTest

final class DictionarySeedTests: XCTestCase {
    func testEmptyStoreGetsTheDefaults() throws {
        let store = InMemoryDictionaryStore()

        XCTAssertTrue(try DictionarySeed.ensureSeeded(store))
        XCTAssertEqual(store.entries(), DictionarySeed.iosDefaults)
        XCTAssertEqual(
            store.apply(to: "Sync thing copied the vault and Fluid Audio ships models"),
            "Syncthing copied the vault and FluidAudio ships models"
        )
    }

    func testNonEmptyStoreIsLeftAlone() throws {
        let store = InMemoryDictionaryStore(entries: [DictionaryEntry(wrong: "mine", correct: "Mine")])

        XCTAssertFalse(try DictionarySeed.ensureSeeded(store))
        XCTAssertEqual(store.entries(), [DictionaryEntry(wrong: "mine", correct: "Mine")])
    }

    func testSeedFixesTheCompoundSplits() {
        let store = InMemoryDictionaryStore(entries: DictionarySeed.iosDefaults)

        XCTAssertEqual(
            store.apply(to: "Sync thing copied the vault and Fluid Audio ships models"),
            "Syncthing copied the vault and FluidAudio ships models"
        )
    }

    func testInteriorCapitalsAreOutOfScope() {
        // The replacer maps a Titlecase match to first-up/rest-lower, so "Langsmith" can
        // never become "LangSmith" through the dictionary. Deliberately not seeded;
        // needs a replacer change (shared Mac behavior) or the M2 editor.
        let store = InMemoryDictionaryStore(entries: DictionarySeed.iosDefaults)

        XCTAssertEqual(store.apply(to: "Langsmith keeps traces"), "Langsmith keeps traces")
    }
}
