import Foundation

/// Groups prompts so the results show where each engine struggles.
public enum BenchCategory: String, CaseIterable, Codable, Sendable {
    case jargon
    case everyday
    case messy
    case numbers
    case long
    case noisy

    public var title: String {
        switch self {
        case .jargon: "Jargon"
        case .everyday: "Everyday"
        case .messy: "Messy speech"
        case .numbers: "Numbers"
        case .long: "Long"
        case .noisy: "Noisy"
        }
    }

    /// How to record this group. Nil means a quiet room at a normal pace.
    public var recordingNote: String? {
        switch self {
        case .messy: "Say the ums and restarts as written."
        case .long: "Each runs 20 to 40 seconds. Keep going through small stumbles."
        case .noisy: "Record these outside, in the car, or with music playing."
        default: nil
        }
    }
}

public struct BenchPrompt: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var category: BenchCategory

    public init(id: String, text: String, category: BenchCategory) {
        self.id = id
        self.text = text
        self.category = category
    }
}

/// What Jack reads aloud for the bake-off: his real vocabulary plus everyday messages.
/// Clips are stored by prompt id, so existing ids and texts never change; new prompts get new ids.
/// Numbers are written the way Jack would type them, so an engine that spells them out loses points.
public enum BenchPrompts {
    public static let all: [BenchPrompt] = [
        BenchPrompt(id: "p01", text: "Parakeet runs on the Neural Engine, so the phone stays cool while I dictate.", category: .jargon),
        BenchPrompt(id: "p02", text: "Ask Lenny to check whether dusty finished the backup last night.", category: .jargon),
        BenchPrompt(id: "p03", text: "The Hermes gateway restarted after the config change, and the logs look clean.", category: .jargon),
        BenchPrompt(id: "p04", text: "LangGraph runs the agent loop and LangSmith keeps every trace.", category: .jargon),
        BenchPrompt(id: "p05", text: "Syncthing copied the Obsidian vault to my phone in under a minute.", category: .jargon),
        BenchPrompt(id: "p06", text: "WhisperKit and FluidAudio both ship Core ML models for Apple silicon.", category: .jargon),
        BenchPrompt(id: "p07", text: "The keyboard posts a Darwin notification and the app starts recording.", category: .jargon),
        BenchPrompt(id: "p08", text: "Can you grab oat milk, eggs, and a bag of coffee on the way home?", category: .everyday),
        BenchPrompt(id: "p09", text: "I'm running a few minutes late, so start the meeting without me.", category: .everyday),
        BenchPrompt(id: "p10", text: "Let's move the review to Thursday afternoon if that works for everyone.", category: .everyday),
        BenchPrompt(id: "p11", text: "So, um, I think we should, uh, push the launch to next week.", category: .messy),
        BenchPrompt(id: "p12", text: "Book a table for seven, no, actually eight people on Friday night.", category: .messy),
        BenchPrompt(id: "p13", text: "The deploy is blocked on the, uh, the migration, not the tests.", category: .messy),
        BenchPrompt(id: "p14", text: "Can you send me the link, the second one, sorry, not the first one?", category: .messy),
        BenchPrompt(id: "p15", text: "My flight leaves at 6:45 tomorrow morning from gate 12.", category: .numbers),
        BenchPrompt(id: "p16", text: "Venmo me $24 for the tickets and $18 for parking.", category: .numbers),
        BenchPrompt(id: "p17", text: "The rent went up $150, so it's $2,400 a month now.", category: .numbers),
        BenchPrompt(
            id: "p18",
            text: "Quick update on the gateway work. The retry change went out this morning and error rates dropped right away. "
                + "I still want to watch it through the evening peak before I call it done, because the last two incidents both "
                + "started around dinner time. If it holds, I'll write it up tomorrow and we can close the ticket and move on to "
                + "the caching work.",
            category: .long
        ),
        BenchPrompt(
            id: "p19",
            text: "Hey, I just got back from the grocery store and realized I forgot the coffee again. I'm going to run back out "
                + "in a bit, so let me know if you need anything else. Also, are we still on for dinner Saturday? I was thinking "
                + "the Thai place near the park, but I'm open to anything if you have a better idea.",
            category: .long
        ),
        BenchPrompt(
            id: "p20",
            text: "The keyboard extension never touches the microphone. It posts a Darwin notification, the app starts the hot "
                + "mic, and Parakeet transcribes the clip on the Neural Engine. The result goes into a shared App Group file, "
                + "and the keyboard inserts it once. If the app dies in the background, the keyboard shows a button to open "
                + "Scrawl and arm it again.",
            category: .long
        ),
        BenchPrompt(id: "p21", text: "I'm walking over now and should be there soon.", category: .noisy),
        BenchPrompt(id: "p22", text: "Can you pick up the dry cleaning on your way back tonight?", category: .noisy),
        BenchPrompt(id: "p23", text: "Remind me to call the landlord about the leaking faucet tomorrow.", category: .noisy),
        BenchPrompt(id: "p24", text: "Tell Lenny to add oat milk and paper towels to the grocery list.", category: .noisy),
        BenchPrompt(id: "p25", text: "The meeting ran long, so I'm going to push our call to later this afternoon.", category: .noisy),
    ]
}
