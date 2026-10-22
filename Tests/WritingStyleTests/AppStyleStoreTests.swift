import WritingStyle
import XCTest

final class AppStyleStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "AppStyleStoreTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testDefaultStyleIsFormalUntilSet() {
        let store = AppStyleStore(defaults: defaults)
        XCTAssertEqual(store.defaultStyle, .formal)

        store.defaultStyle = .veryCasual

        XCTAssertEqual(AppStyleStore(defaults: defaults).defaultStyle, .veryCasual)
    }

    func testAppWithoutAnOverrideUsesTheDefault() {
        let store = AppStyleStore(defaults: defaults)
        store.defaultStyle = .casual

        XCTAssertEqual(store.style(for: nil), .casual)
        XCTAssertEqual(store.style(for: "com.example.unknown"), .casual)
    }

    func testOverrideWinsAndNilRemovesIt() {
        let store = AppStyleStore(defaults: defaults)

        store.setStyle(.veryCasual, for: "com.apple.MobileSMS")
        XCTAssertEqual(store.style(for: "com.apple.MobileSMS"), .veryCasual)
        XCTAssertEqual(store.overrides(), ["com.apple.MobileSMS": .veryCasual])

        store.setStyle(nil, for: "com.apple.MobileSMS")
        XCTAssertEqual(store.overrides(), [:])
        XCTAssertEqual(store.style(for: "com.apple.MobileSMS"), .formal)
    }

    /// The app and the keyboard each hold their own instance over the same App Group suite.
    func testAnotherInstanceSeesOverrides() {
        AppStyleStore(defaults: defaults).setStyle(.casual, for: "com.apple.mobilenotes")

        XCTAssertEqual(AppStyleStore(defaults: defaults).style(for: "com.apple.mobilenotes"), .casual)
    }

    func testOverridesAreStoredIndependentlyByBundleID() {
        let store = AppStyleStore(defaults: defaults)

        store.setStyle(.casual, for: "com.example.first")
        store.setStyle(.veryCasual, for: "com.example.second")

        XCTAssertEqual(defaults.string(forKey: "writingStyle.perApp.com.example.first"), "casual")
        XCTAssertEqual(defaults.string(forKey: "writingStyle.perApp.com.example.second"), "veryCasual")
        XCTAssertNil(defaults.object(forKey: "writingStyle.perApp"))
    }

    func testLegacyOverrideDictionaryCanBeReadAlongsideNewPerAppKeys() {
        defaults.set(["com.example.legacy": "casual"], forKey: "writingStyle.perApp")
        let store = AppStyleStore(defaults: defaults)

        store.setStyle(.veryCasual, for: "com.example.new")

        XCTAssertEqual(store.overrides(), [
            "com.example.legacy": .casual,
            "com.example.new": .veryCasual,
        ])
        XCTAssertEqual(defaults.dictionary(forKey: "writingStyle.perApp") as? [String: String], ["com.example.legacy": "casual"])
    }

    func testRemovingLegacyOverrideShadowsTheOldDictionaryValue() {
        defaults.set(["com.example.legacy": "casual"], forKey: "writingStyle.perApp")
        let store = AppStyleStore(defaults: defaults)

        store.setStyle(nil, for: "com.example.legacy")

        XCTAssertNil(store.overrides()["com.example.legacy"])
        XCTAssertEqual(store.style(for: "com.example.legacy"), .formal)
    }

    func testSeedsWithAFormalDefaultMakeMessagesCasual() {
        let store = AppStyleStore(defaults: defaults)

        store.ensureSeeded()

        XCTAssertEqual(store.overrides(), ["com.apple.MobileSMS": .casual])
    }

    func testSeedsWithAVeryCasualDefaultKeepMailAndNotesFormal() {
        let store = AppStyleStore(defaults: defaults)
        store.defaultStyle = .veryCasual

        store.ensureSeeded()

        XCTAssertEqual(store.overrides(), ["com.apple.mobilemail": .formal, "com.apple.mobilenotes": .formal])
    }

    func testSeedsRunOnceSoARemovedSeedStaysRemoved() {
        let store = AppStyleStore(defaults: defaults)
        store.ensureSeeded()
        store.setStyle(nil, for: "com.apple.MobileSMS")

        store.ensureSeeded()

        XCTAssertEqual(store.overrides(), [:])
    }

    func testSeedsNeverReplaceAnExistingOverride() {
        let store = AppStyleStore(defaults: defaults)
        store.setStyle(.veryCasual, for: "com.apple.MobileSMS")

        store.ensureSeeded()

        XCTAssertEqual(store.style(for: "com.apple.MobileSMS"), .veryCasual)
    }

    func testLegacyDefaultIsAdoptedOnlyWhenNoneIsSet() {
        let store = AppStyleStore(defaults: defaults)

        store.adoptLegacyDefault("casual")
        XCTAssertEqual(store.defaultStyle, .casual)

        store.adoptLegacyDefault("veryCasual")
        XCTAssertEqual(store.defaultStyle, .casual)
    }

    func testMissingOrUnknownLegacyValueIsIgnored() {
        let store = AppStyleStore(defaults: defaults)

        store.adoptLegacyDefault(nil)
        store.adoptLegacyDefault("shouty")

        XCTAssertEqual(store.defaultStyle, .formal)
        XCTAssertNil(defaults.string(forKey: "writingStyle.default"))
    }

    func testNextCyclesThroughEveryStyle() {
        XCTAssertEqual(WritingStyle.formal.next, .casual)
        XCTAssertEqual(WritingStyle.casual.next, .veryCasual)
        XCTAssertEqual(WritingStyle.veryCasual.next, .formal)
    }
}
