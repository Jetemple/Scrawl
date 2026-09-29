@testable import ParakeetProvider
import TranscriptionCore
import XCTest

final class ParakeetModelRoutingTests: XCTestCase {
    func testEachParakeetIDMapsToItsOwnCache() {
        XCTAssertNotEqual(
            ParakeetTranscriptionProvider.cacheURL(for: TranscriptionModelID.parakeetV3)?.path,
            ParakeetTranscriptionProvider.cacheURL(for: TranscriptionModelID.parakeetUltra)?.path
        )
        XCTAssertNotEqual(
            ParakeetTranscriptionProvider.cacheURL(for: TranscriptionModelID.parakeetV3)?.path,
            ParakeetTranscriptionProvider.cacheURL(for: TranscriptionModelID.parakeetTDT110M)?.path
        )
    }

    func testNonParakeetIDHasNoParakeetCache() {
        XCTAssertNil(ParakeetTranscriptionProvider.cacheURL(for: TranscriptionModelID.whisperTurbo))
        XCTAssertNil(ParakeetTranscriptionProvider.cacheURL(for: TranscriptionModelID.moonshineMedium))
    }

    func testCompletenessIsFalseForUnknownEngines() {
        XCTAssertFalse(ParakeetTranscriptionProvider.isCacheComplete(for: TranscriptionModelID.whisperTurbo))
        XCTAssertFalse(ParakeetTranscriptionProvider.isCacheComplete(for: "nope"))
    }

    func testSizeIsNilForUnknownEngines() {
        XCTAssertNil(ParakeetTranscriptionProvider.cacheSizeBytes(for: TranscriptionModelID.whisperTurbo))
        XCTAssertNil(ParakeetTranscriptionProvider.cacheSizeBytes(for: "nope"))
    }
}
