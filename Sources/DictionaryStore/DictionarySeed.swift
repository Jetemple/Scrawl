import Foundation

/// First-launch corrections for words Parakeet v3 splits on Jack's vocabulary, proven by the
/// iOS bake-off. Only Titlecase-shaped corrections are seeded: the replacer maps a Titlecase
/// match to first-up/rest-lower, so interior capitals (LangGraph, LangSmith) cannot be
/// expressed and are left for the future dictionary editor. Seeded only into an empty store,
/// so entries from that editor are never clobbered.
public enum DictionarySeed {
    public static let iosDefaults: [DictionaryEntry] = [
        DictionaryEntry(wrong: "Sync thing", correct: "Syncthing"),
        DictionaryEntry(wrong: "Fluid Audio", correct: "FluidAudio"),
    ]

    /// Writes `iosDefaults` when the store has no entries. Returns whether it seeded.
    @discardableResult
    public static func ensureSeeded<Store: DictionaryStoring>(_ store: Store) throws -> Bool {
        guard store.entries().isEmpty else { return false }
        try store.save(iosDefaults)
        return true
    }
}
