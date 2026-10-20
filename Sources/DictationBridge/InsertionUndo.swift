import Foundation

/// Decides whether the last dictation can be taken back, and how many characters that deletes.
/// The answer is nil unless the field shows the whole dictation right before the cursor, so the
/// undo key never deletes something that wasn't dictated.
public enum InsertionUndo {
    public static func count(for inserted: String, before context: String?) -> Int? {
        guard !inserted.isEmpty, let context, !context.isEmpty else { return nil }
        // Apps often report only the last sentence before the cursor. That ending alone can't
        // tell a long dictation from one Jack edited down to the same ending, so it isn't enough.
        guard context.hasSuffix(inserted) else { return nil }
        return inserted.count
    }
}
