import Foundation

public struct BenchPrompt: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String

    public init(id: String, text: String) {
        self.id = id
        self.text = text
    }
}

/// What Jack reads aloud for the bake-off: his real vocabulary plus everyday messages.
public enum BenchPrompts {
    public static let all: [BenchPrompt] = [
        BenchPrompt(id: "p01", text: "Parakeet runs on the Neural Engine, so the phone stays cool while I dictate."),
        BenchPrompt(id: "p02", text: "Ask Lenny to check whether dusty finished the backup last night."),
        BenchPrompt(id: "p03", text: "The Hermes gateway restarted after the config change, and the logs look clean."),
        BenchPrompt(id: "p04", text: "LangGraph runs the agent loop and LangSmith keeps every trace."),
        BenchPrompt(id: "p05", text: "Syncthing copied the Obsidian vault to my phone in under a minute."),
        BenchPrompt(id: "p06", text: "WhisperKit and FluidAudio both ship Core ML models for Apple silicon."),
        BenchPrompt(id: "p07", text: "The keyboard posts a Darwin notification and the app starts recording."),
        BenchPrompt(id: "p08", text: "Can you grab oat milk, eggs, and a bag of coffee on the way home?"),
        BenchPrompt(id: "p09", text: "I'm running a few minutes late, so start the meeting without me."),
        BenchPrompt(id: "p10", text: "Let's move the review to Thursday afternoon if that works for everyone."),
    ]
}
