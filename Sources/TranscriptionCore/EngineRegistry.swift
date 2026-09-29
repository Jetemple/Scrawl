import Foundation

public struct EngineRegistry: Sendable {
    private let providers: [String: any TranscriptionProvider]
    private let fallbackID: String

    public init(providers: [String: any TranscriptionProvider], fallbackID: String) {
        self.providers = providers
        self.fallbackID = fallbackID
    }

    public func provider(for modelID: String) -> any TranscriptionProvider {
        if let provider = providers[modelID] {
            return provider
        }
        return providers[fallbackID]!
    }
}
