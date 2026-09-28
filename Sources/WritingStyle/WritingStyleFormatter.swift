import Foundation

public enum WritingStyle: String, CaseIterable, Codable, Sendable {
    case formal
    case casual
    case veryCasual

    public var displayName: String {
        switch self {
        case .formal: "Formal"
        case .casual: "Casual"
        case .veryCasual: "Very Casual"
        }
    }
}

public enum WritingStyleFormatter {
    private static let casualSentenceLimit = 10

    public static func apply(style: WritingStyle, to text: String) -> String {
        switch style {
        case .formal:
            return text
        case .casual, .veryCasual:
            let sentences = splitSentences(text)
            if style == .casual, sentences.count > casualSentenceLimit {
                return text
            }
            return sentences.map(dropTerminalPeriod).joined()
        }
    }

    /// Splits on whitespace that follows a bare sentence-ending `.`, keeping the trailing
    /// whitespace attached to the sentence in front of it so rejoining needs no extra spacing
    /// logic. A `.` doesn't end a sentence when it's inside an ellipsis (`...`) or immediately
    /// preceded by a digit (a decimal like `3.5`), since both would otherwise misfire as
    /// sentence boundaries.
    private static func splitSentences(_ text: String) -> [Substring] {
        var sentences: [Substring] = []
        var start = text.startIndex
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            let next = text.index(after: index)
            if char == ".", isSentenceEndingPeriod(text, at: index) {
                var boundary = next
                while boundary < text.endIndex, text[boundary].isWhitespace {
                    boundary = text.index(after: boundary)
                }
                sentences.append(text[start..<boundary])
                start = boundary
                index = boundary
                continue
            }
            index = next
        }
        if start < text.endIndex {
            sentences.append(text[start..<text.endIndex])
        }
        return sentences
    }

    private static func isSentenceEndingPeriod(_ text: String, at index: String.Index) -> Bool {
        let next = text.index(after: index)
        let followedByWhitespaceOrEnd = next == text.endIndex || text[next].isWhitespace
        guard followedByWhitespaceOrEnd else { return false }
        if index > text.startIndex {
            let previous = text.index(before: index)
            if text[previous].isNumber { return false }
            if text[previous] == "." { return false }
        }
        if next < text.endIndex, text[next] == "." { return false }
        return true
    }

    private static func dropTerminalPeriod(_ sentence: Substring) -> Substring {
        var trimmed = sentence
        var trailingWhitespace = Substring("")
        while let last = trimmed.last, last.isWhitespace {
            trailingWhitespace = trimmed.suffix(from: trimmed.index(before: trimmed.endIndex)) + trailingWhitespace
            trimmed = trimmed.dropLast()
        }
        guard trimmed.hasSuffix("."), !trimmed.hasSuffix("...") else { return sentence }
        return trimmed.dropLast() + trailingWhitespace
    }
}
