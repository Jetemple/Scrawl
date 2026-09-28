import Foundation

/// Timing for the delete key's autorepeat: a short pause before it starts, then character
/// deletion that speeds up, then a switch to whole-word deletion once held long enough.
public enum DeleteRepeat {
    /// How long a hold has to last before autorepeat starts.
    public static let initialDelay: TimeInterval = 0.5
    /// How often a character deletes once autorepeat is running (before the word-speed switch).
    public static let characterInterval: TimeInterval = 0.08
    /// Total hold time after which autorepeat switches from characters to whole words.
    public static let wordsAfter: TimeInterval = 1.7
    /// How often a word deletes once autorepeat has switched to word speed.
    public static let wordInterval: TimeInterval = 0.2

    public enum Unit: Equatable, Sendable {
        case character
        case word
    }

    public struct Step: Equatable, Sendable {
        public var unit: Unit
        /// Seconds from now until the next repeat tick.
        public var next: TimeInterval
    }

    /// `heldFor` is the total time the key has been held, including the initial delay.
    public static func step(heldFor: TimeInterval) -> Step {
        if heldFor < initialDelay {
            return Step(unit: .character, next: initialDelay - heldFor)
        }
        if heldFor < wordsAfter {
            return Step(unit: .character, next: characterInterval)
        }
        return Step(unit: .word, next: wordInterval)
    }
}
