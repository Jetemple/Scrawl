import DictationBridge
import XCTest

final class SharedStateStoreTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SharedStateStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testMissingStateReadsAsIdle() {
        XCTAssertEqual(SharedStateStore(directory: directory).readState(), .idle)
    }

    func testStateRoundTripsThroughANewStoreInstance() throws {
        let state = BridgeState(
            phase: .capturing,
            heartbeat: Date(timeIntervalSinceReferenceDate: 1000),
            requestID: UUID(),
            captureStartedAt: Date(timeIntervalSinceReferenceDate: 990),
            message: nil
        )
        try SharedStateStore(directory: directory).writeState(state)

        XCTAssertEqual(SharedStateStore(directory: directory).readState(), state)
    }

    func testRequestRoundTripsAndMissingRequestIsNil() throws {
        let store = SharedStateStore(directory: directory)
        XCTAssertNil(store.readRequest())

        let request = BridgeRequest(issuedAt: Date(timeIntervalSinceReferenceDate: 500))
        try store.writeRequest(request)

        XCTAssertEqual(store.readRequest(), request)
    }

    func testRequestKeepsItsHostApp() throws {
        let request = BridgeRequest(issuedAt: Date(timeIntervalSinceReferenceDate: 1), hostBundleID: "com.apple.MobileSMS")
        try SharedStateStore(directory: directory).writeRequest(request)

        XCTAssertEqual(SharedStateStore(directory: directory).readRequest()?.hostBundleID, "com.apple.MobileSMS")
    }

    func testRequestWrittenBeforeM2cDecodesWithoutAHostApp() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","issuedAt":1}"#

        let request = try JSONDecoder().decode(BridgeRequest.self, from: Data(json.utf8))

        XCTAssertNil(request.hostBundleID)
    }

    func testCorruptStateFileReadsAsIdle() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: directory.appendingPathComponent("bridge-state.json"))

        XCTAssertEqual(SharedStateStore(directory: directory).readState(), .idle)
    }
}
