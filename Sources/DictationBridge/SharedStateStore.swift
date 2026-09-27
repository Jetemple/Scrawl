import Foundation

/// The App Group files shared by the app and the keyboard. Every read goes to disk, so each
/// process always sees the other's latest atomic write.
public final class SharedStateStore {
    private let stateURL: URL
    private let requestURL: URL

    public init(directory: URL) {
        stateURL = directory.appendingPathComponent("bridge-state.json")
        requestURL = directory.appendingPathComponent("bridge-request.json")
    }

    public func readState() -> BridgeState {
        JSONFile.read(BridgeState.self, from: stateURL) ?? .idle
    }

    public func writeState(_ state: BridgeState) throws {
        try JSONFile.write(state, to: stateURL)
    }

    public func readRequest() -> BridgeRequest? {
        JSONFile.read(BridgeRequest.self, from: requestURL)
    }

    public func writeRequest(_ request: BridgeRequest) throws {
        try JSONFile.write(request, to: requestURL)
    }
}
