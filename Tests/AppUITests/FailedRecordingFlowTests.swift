import AppKit
@testable import AppUI
import AudioCapture
import DictionaryStore
import HotkeyEngine
import Permissions
@testable import RecordingOverlay
import SettingsStore
import TextOutput
import TranscriptHistoryStore
import TranscriptionCore
import XCTest

/// Runs the app's own path from a finished recording to pasted text, with a transcriber that can fail.
@MainActor
final class FailedRecordingFlowTests: XCTestCase {
    private var folder: URL!
    private var transcriber: ScriptedTranscriber!
    private var output: RecordedOutput!
    private var settingsStore: SettingsStore!
    private var app: StatusBarAppDelegate!
    private var history: UnreliableHistory!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "flow-\(UUID().uuidString)")
        let models = folder.appending(path: "models")
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        try Data().write(to: models.appending(path: "ggml-small.en.bin"))
        transcriber = ScriptedTranscriber()
        output = RecordedOutput()
        history = UnreliableHistory()
        settingsStore = try SettingsStore(defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))
        app = StatusBarAppDelegate(runtime: AppRuntime(
            permissionManager: PermissionManager(),
            settingsStore: settingsStore,
            overlayController: RecordingOverlayController(),
            hotkeyStateMachine: HotkeyGestureStateMachine(),
            audioCaptureService: UnusedAudioCapture(),
            textOutputTarget: output,
            dictionaryStore: InMemoryDictionaryStore(),
            transcriptHistoryStore: history,
            whisperProvider: transcriber,
            modelsDirectoryURL: models,
            whisperExecutableURL: URL(filePath: "/usr/bin/true"),
            disableGPU: false,
            recommendedDefaultModelID: "ggml-small.en",
            failedRecordingsDirectoryURL: folder.appending(path: "Failed Recordings")
        ))
        app.failedRecordingsItem = NSMenuItem()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testAPastedDictationLeavesNoAudio() async throws {
        let audio = try writeSilentRecording(in: folder)
        transcriber.results = [.success("hello")]

        await app.transcribeAndPaste(dictation(audio))

        XCTAssertEqual(output.texts, ["hello"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: audio.path))
        XCTAssertEqual(kept(), [])
        app.refreshFailedRecordingsMenu()
        XCTAssertEqual(app.failedRecordingsItem?.isHidden, true)
    }

    func testAFailedDictationCanBeRetriedFromTheMenuAndIsDeletedOncePasted() async throws {
        let audio = try writeSilentRecording(in: folder, seconds: 40)
        transcriber.results = [.failure(ChipBusy()), .success("the forty seconds I nearly lost")]

        await app.transcribeAndPaste(dictation(audio))

        XCTAssertEqual(output.texts, [])
        XCTAssertEqual(kept(), [audio.lastPathComponent])
        app.refreshFailedRecordingsMenu()
        let menuItem = try XCTUnwrap(app.failedRecordingsItem)
        XCTAssertFalse(menuItem.isHidden)
        let retry = try XCTUnwrap(menuItem.submenu?.items.first)
        XCTAssertTrue(retry.title.hasPrefix("Retry: "), retry.title)
        XCTAssertTrue(retry.title.contains("40"), retry.title)

        app.retryFailedRecording(retry)
        try await waitUntil { self.kept().isEmpty }

        XCTAssertEqual(output.texts, ["the forty seconds I nearly lost"])
    }

    func testARetryThatFailsKeepsTheRecording() async throws {
        let audio = try writeSilentRecording(in: folder)
        transcriber.results = [.failure(ChipBusy()), .failure(TranscriptionError.noSpeechDetected)]
        await app.transcribeAndPaste(dictation(audio))
        app.refreshFailedRecordingsMenu()

        try app.retryFailedRecording(XCTUnwrap(app.failedRecordingsItem?.submenu?.items.first))
        try await waitUntil { self.transcriber.results.isEmpty && !self.app.hasActiveOperation }

        XCTAssertEqual(kept(), [audio.lastPathComponent])
    }

    func testARecordingWithoutSpeechIsNotKept() async throws {
        let audio = try writeSilentRecording(in: folder)
        transcriber.results = [.failure(TranscriptionError.noSpeechDetected)]

        await app.transcribeAndPaste(dictation(audio))

        XCTAssertFalse(FileManager.default.fileExists(atPath: audio.path))
        XCTAssertEqual(kept(), [])
    }

    func testAFailureIsKeptEvenWhenANewerRecordingHasStarted() async throws {
        let audio = try writeSilentRecording(in: folder)
        transcriber.results = [.failure(ChipBusy())]
        let recording = dictation(audio)
        app.activeOperationGeneration.beginActiveOperation()

        await app.transcribeAndPaste(recording)

        XCTAssertEqual(kept(), [audio.lastPathComponent])
    }

    func testTextThatWasNeitherPastedNorSavedKeepsItsRecording() async throws {
        output.error = TextOutputError.accessibilityPermissionRequired
        try settingsStore.mutate { $0.isTranscriptHistoryEnabled = false }
        let lost = try writeSilentRecording(in: folder)
        transcriber.results = [.success("one"), .success("two")]
        await app.transcribeAndPaste(dictation(lost))
        XCTAssertEqual(kept(), [lost.lastPathComponent])

        try settingsStore.mutate { $0.isTranscriptHistoryEnabled = true }
        let saved = try writeSilentRecording(in: folder)
        await app.transcribeAndPaste(dictation(saved))
        XCTAssertEqual(kept(), [lost.lastPathComponent])
        XCTAssertEqual(app.runtime.transcriptHistoryStore.records().map(\.text), ["two"])
    }

    func testTextThatWasNotPastedKeepsItsRecordingWhenTheHistoryCannotBeSaved() async throws {
        output.error = TextOutputError.accessibilityPermissionRequired
        history.error = CocoaError(.fileWriteOutOfSpace)
        let audio = try writeSilentRecording(in: folder)
        transcriber.results = [.success("nowhere to be found")]

        await app.transcribeAndPaste(dictation(audio))

        XCTAssertEqual(kept(), [audio.lastPathComponent])
    }

    func testTurningHistoryOffDuringADictationKeepsTextThatWasNotPasted() async throws {
        let audio = try writeSilentRecording(in: folder)
        transcriber.results = [.success("superseded")]
        let settings: SettingsStore = settingsStore
        transcriber.whileTranscribing = { try settings.mutate { $0.isTranscriptHistoryEnabled = false } }
        let recording = dictation(audio)
        app.activeOperationGeneration.beginActiveOperation()

        await app.transcribeAndPaste(recording)

        XCTAssertEqual(output.texts, [])
        XCTAssertEqual(kept(), [audio.lastPathComponent])
    }

    func testAKeptRecordingAlwaysSaysWhereToRetryIt() async throws {
        try settingsStore.mutate { $0.isTranscriptHistoryEnabled = false }
        output.error = TextOutputError.accessibilityPermissionRequired

        transcriber.results = [.success("not pasted")]
        try await app.transcribeAndPaste(dictation(writeSilentRecording(in: folder)))
        let notPasted = try XCTUnwrap(app.runtime.overlayController.shownText)
        XCTAssertTrue(notPasted.hasPrefix("Couldn't paste. Retry it from the Scrawl menu."), notPasted)
        XCTAssertTrue(notPasted.contains("Accessibility permission"), notPasted)

        transcriber.results = [.failure(TranscriptionError.timedOut(seconds: 60))]
        try await app.transcribeAndPaste(dictation(writeSilentRecording(in: folder)))
        let timedOut = try XCTUnwrap(app.runtime.overlayController.shownText)
        XCTAssertTrue(timedOut.contains("timed out"), timedOut)
        XCTAssertTrue(timedOut.contains("retry it from the Scrawl menu"), timedOut)

        transcriber.results = [.success("superseded")]
        let earlier = try dictation(writeSilentRecording(in: folder))
        app.activeOperationGeneration.beginActiveOperation()
        await app.transcribeAndPaste(earlier)
        XCTAssertEqual(
            app.runtime.overlayController.shownText,
            "Earlier dictation wasn't pasted. Retry it from the Scrawl menu."
        )
        XCTAssertEqual(kept().count, 3)
    }

    private func dictation(_ audio: URL) -> RecordingToPaste {
        RecordingToPaste(
            audioURL: audio,
            durationMS: 1000,
            target: nil,
            operationGeneration: app.activeOperationGeneration.current,
            reason: "Hold release",
            isRetry: false
        )
    }

    private func kept() -> [String] {
        app.runtime.failedRecordingStore.recordings().map(\.url.lastPathComponent)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(condition(), "Timed out")
    }
}

private struct ChipBusy: Error {}

private final class ScriptedTranscriber: TranscriptionProvider, @unchecked Sendable {
    var results: [Result<String, Error>] = []
    var whileTranscribing: () throws -> Void = {}

    func transcribe(_: TranscriptionRequest) async throws -> TranscriptionResult {
        try whileTranscribing()
        return try TranscriptionResult(text: results.removeFirst().get(), latencyMS: 1)
    }
}

private final class RecordedOutput: TextOutputTarget, @unchecked Sendable {
    var texts: [String] = []
    var error: Error?

    func output(_ text: String, markPrivate _: Bool) async throws {
        if let error {
            throw error
        }
        texts.append(text)
    }
}

private final class UnreliableHistory: TranscriptHistoryStoring, @unchecked Sendable {
    private let store = InMemoryTranscriptHistoryStore()
    var error: Error?

    func records() -> [TranscriptRecord] {
        store.records()
    }

    func add(_ record: TranscriptRecord) throws {
        if let error {
            throw error
        }
        try store.add(record)
    }

    func delete(ids: Set<UUID>) throws {
        try store.delete(ids: ids)
    }

    func clear() throws {
        try store.clear()
    }
}

private struct UnusedAudioCapture: AudioCaptureServing {
    func startCapture() throws {}
    func stopCapture() throws -> URL {
        URL(filePath: "/dev/null")
    }

    func currentAveragePower() -> Float? {
        nil
    }
}
