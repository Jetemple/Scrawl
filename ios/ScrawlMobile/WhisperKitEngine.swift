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

    /// Loads the model WhisperKit recommends for this iPhone. The first call downloads it from
    /// Hugging Face and compiles it for the Neural Engine, which can take several minutes.
    static func load() async throws -> WhisperKitEngine {
        let modelName = WhisperKit.recommendedModels().default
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
