import DictationBridge
import XCTest

final class ScrawlBrandTests: XCTestCase {
    func testCoralMatchesTheMacOSBrandAccent() {
        XCTAssertEqual(ScrawlBrand.coral.red, 0.95, accuracy: 0.0001)
        XCTAssertEqual(ScrawlBrand.coral.green, 0.36, accuracy: 0.0001)
        XCTAssertEqual(ScrawlBrand.coral.blue, 0.30, accuracy: 0.0001)
    }
}
