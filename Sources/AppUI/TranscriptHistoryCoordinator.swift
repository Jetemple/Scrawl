import Foundation
import SettingsStore
import TranscriptHistoryStore

/// The live app must own one instance and route all transcript-history mutations through it.
final class TranscriptHistoryCoordinator: @unchecked Sendable {
    let settingsStore: SettingsStore
    let historyStore: any TranscriptHistoryStoring
    private let lock = NSLock()
    private let defaults: UserDefaults
    private static let lifetimeWordsKey = "scrawl.lifetimeWords"

    init(settingsStore: SettingsStore, historyStore: any TranscriptHistoryStoring, defaults: UserDefaults = .standard) {
        self.settingsStore = settingsStore
        self.historyStore = historyStore
        self.defaults = defaults
    }

    /// Every word dictated, history on or off. Seeded once from retained history and kept
    /// separately, so clearing or capping history never lowers it.
    var lifetimeWords: Int {
        lock.withLock { lifetimeWordsUnlocked().total }
    }

    private func lifetimeWordsUnlocked() -> LifetimeWords {
        if defaults.object(forKey: Self.lifetimeWordsKey) != nil {
            return LifetimeWords(total: defaults.integer(forKey: Self.lifetimeWordsKey))
        }
        let seeded = LifetimeWords(seedingFrom: historyStore.records())
        defaults.set(seeded.total, forKey: Self.lifetimeWordsKey)
        return seeded
    }

    /// Returns whether the text was saved. It is not while the history is turned off.
    @discardableResult
    func add(
        text: String,
        createdAt: Date = .now,
        recordingDurationMS: Int? = nil,
        transcriptionLatencyMS: Int? = nil,
        appBundleID: String? = nil
    ) throws -> Bool {
        try lock.withLock {
            let record = TranscriptRecord(
                id: UUID(),
                createdAt: createdAt,
                text: text,
                recordingDurationMS: recordingDurationMS,
                transcriptionLatencyMS: transcriptionLatencyMS,
                appBundleID: appBundleID
            )
            var lifetime = lifetimeWordsUnlocked()
            lifetime.add(record)
            defaults.set(lifetime.total, forKey: Self.lifetimeWordsKey)
            guard settingsStore.load().isTranscriptHistoryEnabled else { return false }
            try historyStore.add(record)
            return true
        }
    }

    func setEnabled(_ enabled: Bool) throws {
        try lock.withLock {
            if !enabled {
                try historyStore.clear()
            }
            try settingsStore.mutate { $0.isTranscriptHistoryEnabled = enabled }
        }
    }
}

private extension NSLock {
    func withLock<Result>(_ body: () throws -> Result) rethrows -> Result {
        lock()
        defer { unlock() }
        return try body()
    }
}
