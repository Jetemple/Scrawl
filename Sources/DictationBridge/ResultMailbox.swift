import Foundation

public struct DictationResult: Codable, Equatable, Sendable {
    public var requestID: UUID
    public var text: String?
    public var errorMessage: String?
    public var createdAt: Date

    public init(requestID: UUID, text: String?, errorMessage: String?, createdAt: Date) {
        self.requestID = requestID
        self.text = text
        self.errorMessage = errorMessage
        self.createdAt = createdAt
    }
}

/// Single-slot, consume-once handoff of a finished dictation from the app to the keyboard.
public final class ResultMailbox {
    public static let maxAge: TimeInterval = 30

    private let fileURL: URL

    public init(directory: URL) {
        fileURL = directory.appendingPathComponent("bridge-result.json")
    }

    public func deposit(_ result: DictationResult) throws {
        try JSONFile.write(result, to: fileURL)
    }

    /// Returns the result for `requestID` and deletes it. A result older than `maxAge` is
    /// deleted and never delivered. A result for a different request stays for its owner.
    public func consume(requestID: UUID, now: Date = Date()) -> DictationResult? {
        guard let result = JSONFile.read(DictationResult.self, from: fileURL) else { return nil }
        if now.timeIntervalSince(result.createdAt) > Self.maxAge {
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
        guard result.requestID == requestID else { return nil }
        try? FileManager.default.removeItem(at: fileURL)
        return result
    }
}
