import Foundation

/// Decides whether dictated text needs a leading space so it reads naturally after the text
/// already before the cursor.
public enum InsertionSpacing {
    private static let attachesToPreviousWord: Set<Character> = [".", ",", "!", "?", ";", ":", ")", "'", "\u{2019}"]
    private static let opensAGroup: Set<Character> = ["(", "[", "{", "\u{201C}", "/"]

    public static func text(_ text: String, insertedAfter context: String?) -> String {
        guard let context, let last = context.last, let first = text.first else { return text }
        if last.isWhitespace || first.isWhitespace { return text }
        if attachesToPreviousWord.contains(first) || opensAGroup.contains(last) { return text }
        return " " + text
    }
}
