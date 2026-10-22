import WritingStyle
import XCTest

final class StylePreviewTests: XCTestCase {
    func testPreviewSourceRendersDifferentlyPerStyle() {
        XCTAssertEqual(
            WritingStyleFormatter.apply(style: .formal, to: WritingStyle.previewSource),
            "Are you free for lunch tomorrow? Let me know what works."
        )
        XCTAssertEqual(
            WritingStyleFormatter.apply(style: .casual, to: WritingStyle.previewSource),
            "Are you free for lunch tomorrow? Let me know what works"
        )
        XCTAssertEqual(
            WritingStyleFormatter.apply(style: .veryCasual, to: WritingStyle.previewSource),
            "are you free for lunch tomorrow? let me know what works"
        )
    }
}
