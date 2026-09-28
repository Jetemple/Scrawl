import Foundation
import WhisperKit

/// The bake-off challenger. This is the only file that imports WhisperKit: its
/// `TranscriptionResult` clashes with TranscriptionCore's, and Swift resolves type names per file.
final class WhisperKitEngine: @unchecked Sendable {
    let modelName: String
    private let pipe: WhisperKit

    private init(modelName: String, pipe: WhisperKit) {
        self.modelName = modelName
        self.pipe = pipe
    }

    /// WhisperKit's own default on A16 to A18 iPhones is `openai_whisper-base`, far smaller than
    /// Parakeet v3, so the bake-off pins the large-v3 turbo build it lists as supported instead.
    static let modelName = "openai_whisper-large-v3-v20240930_turbo_632MB"

    /// The first call downloads about 630 MB from Hugging Face and compiles it for the Neural
    /// Engine, which can take several minutes.
    static func load() async throws -> WhisperKitEngine {
        let modelName = Self.modelName
        let pipe = try await WhisperKit(WhisperKitConfig(model: modelName))
        return WhisperKitEngine(modelName: modelName, pipe: pipe)
    }

    func transcribe(_ url: URL) async throws -> String {
        let results = try await pipe.transcribe(
            audioPath: url.path,
            decodeOptions: DecodingOptions(language: "en", skipSpecialTokens: true)
        )
        return results.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
