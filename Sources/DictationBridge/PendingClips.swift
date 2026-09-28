import Foundation

/// A dictation that hasn't become text yet: still recording, or recorded and waiting on (or
/// having failed) transcription. `attempts` counts transcription tries so recovery can give up
/// after `DictationHost.autoRetryLimit`.
public struct PendingClip: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var requestID: UUID?
    public var createdAt: Date
    public var duration: TimeInterval?
    public var attempts: Int
    public var lastError: String?
    /// Copied from the request so a retry, even after a relaunch, uses the right app's style.
    public var hostBundleID: String?

    public init(
        id: UUID,
        requestID: UUID?,
        createdAt: Date,
        duration: TimeInterval?,
        attempts: Int,
        lastError: String?,
        hostBundleID: String? = nil
    ) {
        self.id = id
        self.requestID = requestID
        self.createdAt = createdAt
        self.duration = duration
        self.attempts = attempts
        self.lastError = lastError
        self.hostBundleID = hostBundleID
    }
}

/// Durable storage for dictation audio and its metadata, so a kill or crash mid-transcription is
/// recoverable instead of silently losing the words. Lives in the app's own container (never the
/// App Group; the keyboard never touches audio), excluded from backup.
public struct PendingClips: Sendable {
    public static let maxAge: TimeInterval = 7 * 24 * 60 * 60

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func audioURL(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).caf")
    }

    private func metadataURL(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).json")
    }

    public func save(_ clip: PendingClip) throws {
        try JSONFile.write(clip, to: metadataURL(for: clip.id))
        var directoryToExclude = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directoryToExclude.setResourceValues(values)
    }

    public func clip(_ id: UUID) -> PendingClip? {
        JSONFile.read(PendingClip.self, from: metadataURL(for: id))
    }

    public func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: audioURL(for: id))
        try? FileManager.default.removeItem(at: metadataURL(for: id))
    }

    /// Every clip that is readable, not expired, and has an audio file on disk. Cleans up as it
    /// goes: an expired or unreadable metadata file is removed (its audio too, if any), and an
    /// audio file with no matching metadata is removed as an orphan. Sorted oldest first.
    public func all(now: Date = Date()) -> [PendingClip] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else { return [] }

        var validIDs = Set<UUID>()
        var results: [PendingClip] = []
        for url in entries where url.pathExtension == "json" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
            guard let clip = JSONFile.read(PendingClip.self, from: url) else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            guard now.timeIntervalSince(clip.createdAt) < Self.maxAge else {
                remove(id)
                continue
            }
            guard FileManager.default.fileExists(atPath: audioURL(for: id).path) else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            validIDs.insert(id)
            results.append(clip)
        }
        for url in entries where url.pathExtension == "caf" {
            let id = url.deletingPathExtension().lastPathComponent
            if let uuid = UUID(uuidString: id), !validIDs.contains(uuid) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        return results.sorted { $0.createdAt < $1.createdAt }
    }
}
