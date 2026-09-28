import DictationBridge
import XCTest

final class PendingClipsTests: XCTestCase {
    private func makeStore() -> (PendingClips, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PendingClipsTests-\(UUID().uuidString)", isDirectory: true)
        return (PendingClips(directory: directory), directory)
    }

    override func tearDown() {
        // Individual tests register their own teardown via addTeardownBlock.
    }

    func testSaveThenReadBackByID() throws {
        let (clips, directory) = makeStore()
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let clip = PendingClip(id: UUID(), requestID: nil, createdAt: Date(), duration: nil, attempts: 0, lastError: nil)

        try clips.save(clip)

        XCTAssertEqual(clips.clip(clip.id), clip)
    }

    func testAudioURLLivesNextToTheMetadata() throws {
        let (clips, directory) = makeStore()
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let id = UUID()

        XCTAssertEqual(clips.audioURL(for: id).lastPathComponent, "\(id.uuidString).caf")
    }

    func testSavingExcludesTheDirectoryFromBackup() throws {
        let (clips, directory) = makeStore()
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let clip = PendingClip(id: UUID(), requestID: nil, createdAt: Date(), duration: nil, attempts: 0, lastError: nil)

        try clips.save(clip)

        let values = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testRemoveDeletesAudioThenMetadata() throws {
        let (clips, directory) = makeStore()
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let clip = PendingClip(id: UUID(), requestID: nil, createdAt: Date(), duration: nil, attempts: 0, lastError: nil)
        try clips.save(clip)
        try Data([0, 1, 2]).write(to: clips.audioURL(for: clip.id))

        clips.remove(clip.id)

        XCTAssertNil(clips.clip(clip.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: clips.audioURL(for: clip.id).path))
    }

    func testAllExcludesExpiredClips() throws {
        let (clips, directory) = makeStore()
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let old = PendingClip(
            id: UUID(), requestID: nil,
            createdAt: Date().addingTimeInterval(-PendingClips.maxAge - 1),
            duration: 1, attempts: 0, lastError: nil
        )
        let fresh = PendingClip(id: UUID(), requestID: nil, createdAt: Date(), duration: 1, attempts: 0, lastError: nil)
        try clips.save(old)
        try Data([0]).write(to: clips.audioURL(for: old.id))
        try clips.save(fresh)
        try Data([0]).write(to: clips.audioURL(for: fresh.id))

        let all = clips.all()

        XCTAssertEqual(all.map(\.id), [fresh.id])
        XCTAssertNil(clips.clip(old.id), "expired clips are removed, not just filtered")
    }

    func testAllExcludesClipsWithNoAudioFile() throws {
        let (clips, directory) = makeStore()
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let clip = PendingClip(id: UUID(), requestID: nil, createdAt: Date(), duration: nil, attempts: 0, lastError: nil)
        try clips.save(clip)
        // No audio file written for this one.

        XCTAssertEqual(clips.all(), [])
        XCTAssertNil(clips.clip(clip.id))
    }

    func testAllRemovesOrphanAudioWithNoMetadata() throws {
        let (clips, directory) = makeStore()
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let orphanID = UUID()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data([0]).write(to: clips.audioURL(for: orphanID))

        _ = clips.all()

        XCTAssertFalse(FileManager.default.fileExists(atPath: clips.audioURL(for: orphanID).path))
    }

    func testAllSortsByCreatedAt() throws {
        let (clips, directory) = makeStore()
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let earlier = PendingClip(
            id: UUID(), requestID: nil, createdAt: Date().addingTimeInterval(-100), duration: 1, attempts: 0, lastError: nil
        )
        let later = PendingClip(id: UUID(), requestID: nil, createdAt: Date(), duration: 1, attempts: 0, lastError: nil)
        try clips.save(later)
        try Data([0]).write(to: clips.audioURL(for: later.id))
        try clips.save(earlier)
        try Data([0]).write(to: clips.audioURL(for: earlier.id))

        XCTAssertEqual(clips.all().map(\.id), [earlier.id, later.id])
    }

    func testClipKeepsItsHostApp() throws {
        let (clips, directory) = makeStore()
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let clip = PendingClip(
            id: UUID(), requestID: nil, createdAt: Date(), duration: nil, attempts: 0, lastError: nil,
            hostBundleID: "com.apple.mobilenotes"
        )

        try clips.save(clip)

        XCTAssertEqual(clips.clip(clip.id)?.hostBundleID, "com.apple.mobilenotes")
    }

    func testClipWrittenBeforeM2cDecodesWithoutAHostApp() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","createdAt":1,"attempts":0}"#

        let clip = try JSONDecoder().decode(PendingClip.self, from: Data(json.utf8))

        XCTAssertNil(clip.hostBundleID)
    }
}
