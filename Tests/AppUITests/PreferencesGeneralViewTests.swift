import AppKit
@testable import AppUI
import Permissions
import SettingsStore
import WritingStyle
import XCTest

final class PreferencesGeneralViewTests: XCTestCase {
    func testStylePopupListsAllStylesWithLivePreview() {
        var selected: [WritingStyle] = []
        let view = PreferencesGeneralView(
            setHotkey: {},
            requestMicrophone: {},
            requestAccessibility: {},
            setModelOffloadPolicy: { _ in },
            setWritingStyle: { selected.append($0) }
        )

        XCTAssertEqual(view.writingStyleChoices, ["Formal", "Casual", "Very Casual"])
        view.selectWritingStyle(.veryCasual)
        XCTAssertEqual(selected, [.veryCasual])
        XCTAssertEqual(view.stylePreviewText, "are you free for lunch tomorrow? let me know what works")
    }

    func testUpdateSelectsStoredStyle() {
        let view = PreferencesGeneralView(
            setHotkey: {},
            requestMicrophone: {},
            requestAccessibility: {},
            setModelOffloadPolicy: { _ in },
            setWritingStyle: { _ in }
        )
        var settings = AppSettings()
        settings.writingStyle = .casual
        view.update(
            settings: settings,
            microphoneStatus: .authorized,
            accessibilityStatus: .authorized,
            isCapturingHotkey: false,
            launchAtLoginEnabled: false
        )

        XCTAssertEqual(view.stylePreviewText, "Are you free for lunch tomorrow? Let me know what works")
    }
}
