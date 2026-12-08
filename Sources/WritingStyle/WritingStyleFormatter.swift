import Foundation

public enum WritingStyle: String, CaseIterable, Codable, Sendable {
    case formal
    case casual
    case veryCasual

    /// The demo sentence rendered live in Settings so each style shows what it does.
    public static let previewSource = "Are you free for lunch tomorrow? Let me know what works."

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

    /// Casual-style formatting, mimicking Wispr Flow's messaging behavior: only the trailing
    /// period goes, so interior sentence boundaries survive and the text still reads
    /// grammatically. `?` and `!` are always kept, as are ellipses and decimal points.
    /// Casual bails out past 10 sentences (a long passage keeps formal punctuation).
    /// Very Casual applies the same single strip with no length limit and lowercases everything,
    /// matching how people actually type casual texts.
    public static func apply(style: WritingStyle, to text: String) -> String {
        switch style {
        case .formal:
            return text
        case .casual:
            if splitSentences(text).count > casualSentenceLimit {
                return text
            }
            return dropTrailingPeriod(text)
        case .veryCasual:
            return dropTrailingPeriod(text).lowercased()
        }
    }

    /// Drops one trailing bare `.`, preserving any trailing whitespace after it. A `...` ending
    /// is left as-is, since stripping it would corrupt the punctuation entirely. No digit check
    /// is needed: a decimal like `3.5` never ends the string with a bare `.`, while a
    /// sentence-terminal period after a number (`Chapter 5.`) strips just like any other.
    private static func dropTrailingPeriod(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex, text[text.index(before: end)].isWhitespace {
            end = text.index(before: end)
        }
        guard end > text.startIndex, text[text.index(before: end)] == "." else { return text }
        let dotIndex = text.index(before: end)
        if dotIndex > text.startIndex, text[text.index(before: dotIndex)] == "." {
            return text
        }
        return String(text[..<dotIndex]) + text[end...]
    }

    /// Splits on sentence boundaries to count sentences for Casual's length cap: a bare `.`
    /// (not inside an ellipsis or a decimal like `3.5`), `?`, or `!` followed by
    /// whitespace-or-end. Splitting exists only for counting now that formatting strips just
    /// the trailing period, so over-splitting numbered items is harmless.
    private static func splitSentences(_ text: String) -> [Substring] {
        var sentences: [Substring] = []
        var start = text.startIndex
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            let next = text.index(after: index)
            let isBoundary: Bool = if char == "." {
                isSentenceEndingPeriod(text, at: index)
            } else if char == "?" || char == "!" {
                next == text.endIndex || text[next].isWhitespace
            } else {
                false
            }
            if isBoundary {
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
        if index > text.startIndex, text[text.index(before: index)] == "." {
            return false
        }
        if next < text.endIndex, text[next] == "." {
            return false
        }
        if index > text.startIndex, text[text.index(before: index)].isNumber,
           next < text.endIndex, text[next].isNumber
        {
            return false
        }
        return true
    }
}
