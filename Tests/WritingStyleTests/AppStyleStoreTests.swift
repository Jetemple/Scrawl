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
