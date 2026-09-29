import TranscriptionCore
import XCTest

private final class StubProvider: TranscriptionProvider, @unchecked Sendable {
    let text: String

    init(text: String) {
        self.text = text
    }

    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        TranscriptionResult(
            text: "\(text):\(request.modelID)",
            latencyMS: 1
        )
    }
}

final class EngineRegistryTests: XCTestCase {
    func testRoutesEachEngineToItsProvider() async throws {
        let registry = EngineRegistry(
            providers: [
                TranscriptionModelID.parakeetV3: StubProvider(text: "v3"),
                TranscriptionModelID.parakeetUltra: StubProvider(text: "ultra"),
            ],
            fallbackID: TranscriptionModelID.parakeetV3
        )
        let ultra = try await registry.provider(for: TranscriptionModelID.parakeetUltra)
            .transcribe(TranscriptionRequest(audioFileURL: URL(fileURLWithPath: "/tmp/a.wav"), modelID: TranscriptionModelID.parakeetUltra))
        XCTAssertEqual(ultra.text, "ultra:parakeet-ultra")
    }

    func testUnknownIDFallsBackToV3() async throws {
        let registry = EngineRegistry(
            providers: [TranscriptionModelID.parakeetV3: StubProvider(text: "v3")],
            fallbackID: TranscriptionModelID.parakeetV3
        )
        let result = try await registry.provider(for: "nope")
            .transcribe(TranscriptionRequest(audioFileURL: URL(fileURLWithPath: "/tmp/a.wav"), modelID: "nope"))
        XCTAssertEqual(result.text, "v3:nope")
    }
}
