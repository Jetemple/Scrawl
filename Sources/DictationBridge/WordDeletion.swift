import Foundation

/// How many characters "delete one word" removes, matching how most keyboards handle it: trailing
/// whitespace goes with the word before it, but a newline stops the scan (deleting across a line
/// break one word at a time would delete the whole previous line in one repeat tick).
public enum WordDeletion {
    public static func count(before text: String?) -> Int {
        guard let text, !text.isEmpty else { return 1 }
        let characters = Array(text)
        guard characters.last != "\n" else { return 1 }

        var index = characters.count
        // Consume trailing spaces/tabs (not newlines).
        while index > 0, characters[index - 1] == " " || characters[index - 1] == "\t" {
            index -= 1
        }
        // Consume the word itself: a run of non-whitespace.
        while index > 0, !characters[index - 1].isWhitespace {
            index -= 1
        }
        let deleted = characters.count - index
        return max(deleted, 1)
    }
}
