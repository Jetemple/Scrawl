import SettingsStore
import WritingStyle
import XCTest

final class AppSettingsDecodingTests: XCTestCase {
    func testModelOffloadDefaultsToFiveMinutes() {
        XCTAssertEqual(AppSettings().modelOffloadPolicy, .fiveMinutes)
        XCTAssertEqual(AppSettings().modelOffloadPolicy.idleSeconds, 300)
    }

    func testModelOffloadPolicyRoundTrips() throws {
        let data = try JSONEncoder().encode(AppSettings(modelOffloadPolicy: .never))

        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: data).modelOffloadPolicy, .never)
    }

    func testLegacySettingsDefaultModelOffloadToFiveMinutes() throws {
        let data = try XCTUnwrap("""
        {"defaultModelID":"tiny.en","selectedModelID":"tiny.en","language":"en"}
        """.data(using: .utf8))

        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: data).modelOffloadPolicy, .fiveMinutes)
    }

    func testTranscriptHistoryIsEnabledByDefault() {
        XCTAssertTrue(AppSettings().isTranscriptHistoryEnabled)
    }

    func testWritingStyleDefaultsToFormal() {
        XCTAssertEqual(AppSettings().writingStyle, .formal)
    }

    func testWritingStyleRoundTrips() throws {
        let data = try JSONEncoder().encode(AppSettings(writingStyle: .veryCasual))

        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: data).writingStyle, .veryCasual)
    }

    func testFormattedAppliesTheDefaultStyle() {
        var settings = AppSettings()
        settings.writingStyle = .casual
        XCTAssertEqual(settings.formatted("See you soon."), "See you soon")
    }

    func testLegacySettingsDefaultWritingStyleToFormal() throws {
        let data = try XCTUnwrap("""
        {"defaultModelID":"tiny.en","selectedModelID":"tiny.en","language":"en"}
        """.data(using: .utf8))

        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: data).writingStyle, .formal)
    }

    func testNoStoredSettingsDefaultTranscriptHistoryEnabled() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))

        XCTAssertTrue(SettingsStore(defaults: defaults).load().isTranscriptHistoryEnabled)
    }

    func testLegacySettingsDecodeWithTranscriptHistoryEnabled() throws {
        let data = try XCTUnwrap("""
        {"defaultModelID":"tiny.en","selectedModelID":"tiny.en","language":"en"}
        """.data(using: .utf8))

        XCTAssertTrue(try JSONDecoder().decode(AppSettings.self, from: data).isTranscriptHistoryEnabled)
    }

    func testExplicitlyDisabledTranscriptHistoryRoundTrips() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = SettingsStore(defaults: defaults)

        try store.save(AppSettings(isTranscriptHistoryEnabled: false))

        XCTAssertFalse(store.load().isTranscriptHistoryEnabled)
    }

    func testMalformedSettingsRetainSeparatelyPersistedDisabledTranscriptHistory() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let store = SettingsStore(defaults: defaults)
        try store.save(AppSettings(isTranscriptHistoryEnabled: false))
        defaults.set(Data("malformed".utf8), forKey: "scrawl.settings.v1")

        XCTAssertFalse(store.load().isTranscriptHistoryEnabled)
    }

    func testMalformedSettingsWithoutSeparatePrivacyValueFailClosed() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(Data("malformed".utf8), forKey: "scrawl.settings.v1")

        XCTAssertFalse(SettingsStore(defaults: defaults).load().isTranscriptHistoryEnabled)
    }

    func testStaleLoadDoesNotOverwriteNewerDisabledPrivacyValue() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        try defaults.set(JSONEncoder().encode(AppSettings(isTranscriptHistoryEnabled: true)), forKey: "scrawl.settings.v1")
        defaults.set(false, forKey: "scrawl.settings.transcriptHistoryEnabled")

        _ = SettingsStore(defaults: defaults).load()

        XCTAssertFalse(defaults.bool(forKey: "scrawl.settings.transcriptHistoryEnabled"))
    }

    func testKeepTranscriptsInClipboardHistoryDefaultsToFalse() {
        XCTAssertFalse(AppSettings().keepTranscriptsInClipboardHistory)
    }

    func testKeepTranscriptsInClipboardHistoryRoundTrips() throws {
        let data = try JSONEncoder().encode(AppSettings(keepTranscriptsInClipboardHistory: true))
        XCTAssertTrue(try JSONDecoder().decode(AppSettings.self, from: data).keepTranscriptsInClipboardHistory)
    }

    func testLegacyJSONWithoutClipboardHistoryKeyDecodesToFalse() throws {
        let data = try XCTUnwrap("""
        {"defaultModelID":"tiny.en","selectedModelID":"tiny.en","language":"en"}
        """.data(using: .utf8))
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: data).keepTranscriptsInClipboardHistory)
    }

    func testHasEverAuthorizedAccessibilityDefaultsToFalse() {
        XCTAssertFalse(AppSettings().hasEverAuthorizedAccessibility)
    }

    func testHasEverAuthorizedAccessibilityRoundTrips() throws {
        let data = try JSONEncoder().encode(AppSettings(hasEverAuthorizedAccessibility: true))
        XCTAssertTrue(try JSONDecoder().decode(AppSettings.self, from: data).hasEverAuthorizedAccessibility)
    }

    func testLegacyJSONWithoutAccessibilityGrantKeyDecodesToFalse() throws {
        let data = try XCTUnwrap("""
        {"defaultModelID":"tiny.en","selectedModelID":"tiny.en","language":"en"}
        """.data(using: .utf8))
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: data).hasEverAuthorizedAccessibility)
    }

    func testDecodesLegacyHotkeyDescription() throws {
        let json = """
        {
          "defaultModelID": "tiny.en",
          "selectedModelID": "tiny.en",
          "language": "en",
          "hotkeyDescription": "Right Option"
        }
        """

        let data = try XCTUnwrap(json.data(using: .utf8))
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)

        XCTAssertEqual(decoded.hotkey.keyCode, 61)
        XCTAssertTrue(decoded.hotkey.isModifierKey)
        XCTAssertEqual(decoded.hotkey.displayName, "Right Option")
    }

    func testLegacySettingsSeedChatAppsCasual() throws {
        let data = try XCTUnwrap(#"{"defaultModelID":"tiny.en"}"#.data(using: .utf8))
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(decoded.writingStyle(for: "com.apple.MobileSMS"), .casual)
        XCTAssertEqual(decoded.writingStyle(for: "com.apple.mail"), .formal)
        XCTAssertEqual(decoded.writingStyle(for: nil), .formal)
    }

    func testSeedsMatchingTheDefaultAreSkipped() throws {
        let data = try XCTUnwrap(#"{"writingStyle":"casual"}"#.data(using: .utf8))
        XCTAssertTrue(try JSONDecoder().decode(AppSettings.self, from: data).appWritingStyles.isEmpty)
    }

    func testRemovedSeedStaysRemovedAfterRoundTrip() throws {
        var settings = AppSettings()
        settings.appWritingStyles["com.apple.MobileSMS"] = nil
        settings.appWritingStyles["com.example.notes"] = .veryCasual
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertNil(decoded.appWritingStyles["com.apple.MobileSMS"])
        XCTAssertEqual(decoded.formatted("Hello there.", appBundleID: "com.example.notes"), "hello there")
        XCTAssertEqual(decoded.formatted("Hello there.", appBundleID: "com.example.other"), "Hello there.")
    }

    func testUnrecognizedEnumValuesFallBackWithoutWipingOtherSettings() throws {
        let json = """
        {
          "defaultModelID": "ggml-medium",
          "selectedModelID": "ggml-medium",
          "language": "fr",
          "modelOffloadPolicy": "future_policy",
          "maxRecordingDuration": "future_duration",
          "writingStyle": "future_style"
        }
        """

        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))

        XCTAssertEqual(decoded.selectedModelID, "ggml-medium")
        XCTAssertEqual(decoded.language, "fr")
        XCTAssertEqual(decoded.modelOffloadPolicy, .fiveMinutes)
        XCTAssertEqual(decoded.maxRecordingDuration, .fiveMinutes)
        XCTAssertEqual(decoded.writingStyle, .formal)
    }
}
