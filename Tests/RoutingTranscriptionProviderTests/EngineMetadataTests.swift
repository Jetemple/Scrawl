import TranscriptionCore
import XCTest

final class EngineMetadataTests: XCTestCase {
    func testDefaultEngineIsParakeetV3() {
        XCTAssertEqual(TranscriptionEngine.defaultEngine.modelID, TranscriptionModelID.parakeetV3)
    }

    func testAllEnginesHaveCompleteMetadata() {
        XCTAssertEqual(TranscriptionEngine.all.count, 5)
        XCTAssertEqual(Set(TranscriptionEngine.all.map(\.modelID)).count, 5)
        for engine in TranscriptionEngine.all {
            XCTAssertFalse(engine.displayName.isEmpty, engine.modelID)
            XCTAssertFalse(engine.downloadSize.isEmpty, engine.modelID)
            XCTAssertFalse(engine.blurb.isEmpty, engine.modelID)
        }
    }
}
