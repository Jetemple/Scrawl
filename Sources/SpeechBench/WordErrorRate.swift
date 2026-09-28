import Foundation

/// Word error rate: (substitutions + deletions + insertions) / reference word count, after
/// lowercasing, stripping punctuation, and dropping filler words.
public enum WordErrorRate {
    /// Engines disagree on whether to write these down, and cleanup strips them anyway, so they
    /// never count for or against an engine.
    public static let fillers: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "erm", "hm", "hmm", "mm"]

    public static func normalizedWords(_ text: String) -> [String] {
        text.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            // "2,400" and "2400" are the same number.
            .replacingOccurrences(of: #"(?<=\d),(?=\d)"#, with: "", options: .regularExpression)
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty && !fillers.contains($0) }
    }

    public static func compute(reference: String, hypothesis: String) -> Double {
        let ref = normalizedWords(reference)
        let hyp = normalizedWords(hypothesis)
        guard !ref.isEmpty else { return hyp.isEmpty ? 0 : 1 }
        var previous = Array(0...hyp.count)
        for i in 1...ref.count {
            var current = [i] + Array(repeating: 0, count: hyp.count)
            for j in stride(from: 1, through: hyp.count, by: 1) {
                let substitution = previous[j - 1] + (ref[i - 1] == hyp[j - 1] ? 0 : 1)
                current[j] = min(substitution, previous[j] + 1, current[j - 1] + 1)
            }
            previous = current
        }
        return Double(previous[hyp.count]) / Double(ref.count)
    }
}
