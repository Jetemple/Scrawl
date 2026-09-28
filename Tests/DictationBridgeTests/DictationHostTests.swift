import DictationBridge
import XCTest

private final class FakeEngine: CaptureEngine {
    var isArmed = true
    var beginError: Error?
    var capturedAudio: CapturedAudio?
    var recordedDuration: TimeInterval = 2.5
    private(set) var beginCount = 0
    private(set) var cancelCount = 0
    private(set) var disarmCount = 0
    private(set) var lastBeginURL: URL?

    func beginCapture(to url: URL) throws {
        beginCount += 1
        lastBeginURL = url
        if let beginError { throw beginError }
        try? Data([0, 1, 2, 3]).write(to: url)
    }

    func endCapture() -> CapturedAudio? {
        guard let url = lastBeginURL, capturedAudio != nil || FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        return capturedAudio ?? CapturedAudio(fileURL: url, duration: recordedDuration)
    }

    func cancelCapture() {
        cancelCount += 1
        if let lastBeginURL {
            try? FileManager.default.removeItem(at: lastBeginURL)
        }
    }

    func disarm() {
        disarmCount += 1
        isArmed = false
    }
}

private final class FakeTranscriber: DictationTranscriber {
    var text = "hello world"
    var error: Error?
    var keepsAudioOnFailure = true
    private(set) var fileExistedDuringTranscription: Bool?
    private(set) var lastAudio: CapturedAudio?

    func transcribe(_ audio: CapturedAudio) async throws -> String {
        lastAudio = audio
        fileExistedDuringTranscription = FileManager.default.fileExists(atPath: audio.fileURL.path)
        if let error { throw error }
        return text
    }

    func keepsAudio(after error: Error) -> Bool {
        keepsAudioOnFailure
    }
}

private final class FakeSignals: BridgeSignaling {
    private var handlers: [BridgeSignal: [() -> Void]] = [:]
    private(set) var posted: [BridgeSignal] = []

    func post(_ signal: BridgeSignal) {
        posted.append(signal)
    }

    func observe(_ signal: BridgeSignal, handler: @escaping () -> Void) {
        handlers[signal, default: []].append(handler)
    }

    func fire(_ signal: BridgeSignal) {
        handlers[signal]?.forEach { $0() }
    }
}

private final class TestClock {
    var now = Date(timeIntervalSinceReferenceDate: 100_000)

    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}

private struct ModelExploded: LocalizedError {
    var errorDescription: String? {
        "Model exploded."
    }
}

private struct MicBusy: LocalizedError {
    var errorDescription: String? {
        "mic busy"
    }
}

@MainActor
private final class Harness {
    let directory: URL
    let engine: FakeEngine
    let transcriber: FakeTranscriber
    let signals: FakeSignals
    let clock: TestClock
    let store: SharedStateStore
    let mailbox: ResultMailbox
    let clips: PendingClips
    let host: DictationHost

    init() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DictationHostTests-\(UUID().uuidString)", isDirectory: true)
        let engine = FakeEngine()
        let transcriber = FakeTranscriber()
        let signals = FakeSignals()
        let clock = TestClock()
        let store = SharedStateStore(directory: directory)
        let mailbox = ResultMailbox(directory: directory)
        let clips = PendingClips(directory: directory.appendingPathComponent("pending", isDirectory: true))
        let host = DictationHost(
            engine: engine,
            transcriber: transcriber,
            clips: clips,
            store: store,
            mailbox: mailbox,
            signals: signals,
            now: { clock.now }
        )
        self.directory = directory
        self.engine = engine
        self.transcriber = transcriber
        self.signals = signals
        self.clock = clock
        self.store = store
        self.mailbox = mailbox
        self.clips = clips
        self.host = host
        host.startListening()
        host.engineDidArm()
    }

    @discardableResult
    func issueRequest(hostBundleID: String? = nil) throws -> BridgeRequest {
        let request = BridgeRequest(issuedAt: clock.now, hostBundleID: hostBundleID)
        try store.writeRequest(request)
        return request
    }

    /// Fires `startCapture` for a pending request and lets the fake engine "record" into
    /// whatever file the host asked for.
    func startCaptureWithAudio(hostBundleID: String? = nil) throws -> (request: BridgeRequest, audio: CapturedAudio) {
        let request = try issueRequest(hostBundleID: hostBundleID)
        signals.fire(.startCapture)
        let audio = CapturedAudio(fileURL: engine.lastBeginURL!, duration: 2.5)
        return (request, audio)
    }
}

@MainActor
final class DictationHostTests: XCTestCase {
    private func makeHarness() -> Harness {
        let harness = Harness()
        let directory = harness.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return harness
    }

    func testStartSignalBeginsCaptureForThePendingRequest() throws {
        let h = makeHarness()
        let request = try h.issueRequest()

        h.signals.fire(.startCapture)

        XCTAssertEqual(h.engine.beginCount, 1)
        XCTAssertEqual(h.host.state.phase, .capturing)
        XCTAssertEqual(h.host.state.requestID, request.id)
        XCTAssertEqual(h.host.state.captureStartedAt, h.clock.now)
        XCTAssertEqual(h.store.readState(), h.host.state)
        XCTAssertEqual(h.signals.posted.last, .stateChanged)
    }

    func testStartIsIgnoredWithoutAPendingRequest() {
        let h = makeHarness()

        h.signals.fire(.startCapture)

        XCTAssertEqual(h.engine.beginCount, 0)
        XCTAssertEqual(h.host.state.phase, .armed)
    }

    func testStartIsIgnoredWhenTheEngineIsNotArmed() throws {
        let h = makeHarness()
        h.engine.isArmed = false
        try h.issueRequest()

        h.signals.fire(.startCapture)

        XCTAssertEqual(h.engine.beginCount, 0)
        XCTAssertEqual(h.host.state.phase, .armed)
    }

    func testBeginCaptureFailureDepositsAnError() throws {
        let h = makeHarness()
        h.engine.beginError = MicBusy()
        let request = try h.issueRequest()

        h.signals.fire(.startCapture)

        let result = h.mailbox.consume(requestID: request.id, now: h.clock.now)
        XCTAssertEqual(result?.errorMessage, "Couldn't start recording: mic busy")
        XCTAssertEqual(h.host.state.phase, .armed)
        XCTAssertEqual(h.signals.posted.last, .resultReady)
    }

    func testStopTranscribesDepositsTheResultAndDeletesTheAudio() async throws {
        let h = makeHarness()
        let (request, audio) = try h.startCaptureWithAudio()

        await h.host.stopCapture()

        XCTAssertEqual(h.transcriber.fileExistedDuringTranscription, true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audio.fileURL.path))
        let result = h.mailbox.consume(requestID: request.id, now: h.clock.now)
        XCTAssertEqual(result?.text, "hello world")
        XCTAssertNil(result?.errorMessage)
        XCTAssertEqual(h.host.state.phase, .armed)
        XCTAssertEqual(h.signals.posted.last, .resultReady)
    }

    func testStopSignalRunsTheStopTask() async throws {
        let h = makeHarness()
        let (request, _) = try h.startCaptureWithAudio()

        h.signals.fire(.stopCapture)
        await h.host.stopTask?.value

        XCTAssertEqual(h.mailbox.consume(requestID: request.id, now: h.clock.now)?.text, "hello world")
    }

    func testTranscriptionFailureKeepsTheAudioAndSaysSo() async throws {
        let h = makeHarness()
        h.transcriber.error = ModelExploded()
        let (request, audio) = try h.startCaptureWithAudio()

        await h.host.stopCapture()

        let result = h.mailbox.consume(requestID: request.id, now: h.clock.now)
        XCTAssertNil(result?.text)
        XCTAssertEqual(result?.errorMessage, "Model exploded. Your words are saved in Scrawl.")
        XCTAssertEqual(h.host.state.phase, .armed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: audio.fileURL.path), "kept for retry")
        XCTAssertEqual(h.host.unfinishedClips().count, 1)
        XCTAssertEqual(h.host.unfinishedClips().first?.attempts, 1)
    }

    func testTranscriptionFailureThatDoesNotKeepAudioDiscardsIt() async throws {
        let h = makeHarness()
        h.transcriber.error = ModelExploded()
        h.transcriber.keepsAudioOnFailure = false
        let (request, audio) = try h.startCaptureWithAudio()

        await h.host.stopCapture()

        let result = h.mailbox.consume(requestID: request.id, now: h.clock.now)
        XCTAssertEqual(result?.errorMessage, "Model exploded.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: audio.fileURL.path))
        XCTAssertEqual(h.host.unfinishedClips().count, 0)
    }

    func testMissingAudioDepositsAnError() async throws {
        let h = makeHarness()
        let request = try h.issueRequest()
        h.signals.fire(.startCapture)
        h.engine.capturedAudio = nil
        try? FileManager.default.removeItem(at: h.engine.lastBeginURL!)

        await h.host.stopCapture()

        XCTAssertEqual(
            h.mailbox.consume(requestID: request.id, now: h.clock.now)?.errorMessage,
            "No audio was captured."
        )
        XCTAssertEqual(h.host.unfinishedClips().count, 0)
    }

    func testCancelReturnsToArmedWithoutAResult() throws {
        let h = makeHarness()
        let request = try h.issueRequest()
        h.signals.fire(.startCapture)

        h.signals.fire(.cancelCapture)

        XCTAssertEqual(h.engine.cancelCount, 1)
        XCTAssertEqual(h.host.state.phase, .armed)
        XCTAssertNil(h.mailbox.consume(requestID: request.id, now: h.clock.now))
        XCTAssertFalse(h.signals.posted.contains(.resultReady))
    }

    func testIdleDisarmFiresAtTheTimeoutAndNotBefore() {
        let h = makeHarness()

        h.clock.advance(179)
        h.host.tick()
        XCTAssertEqual(h.host.state.phase, .armed)

        h.clock.advance(1)
        h.host.tick()
        XCTAssertEqual(h.host.state.phase, .idle)
        XCTAssertEqual(h.host.state.message, "Mic turned off after 3 minutes idle.")
        XCTAssertEqual(h.engine.disarmCount, 1)
    }

    func testNoIdleDisarmWhileCapturing() throws {
        let h = makeHarness()
        try h.issueRequest()
        h.signals.fire(.startCapture)

        h.clock.advance(200)
        h.host.tick()

        XCTAssertEqual(h.host.state.phase, .capturing)
        XCTAssertEqual(h.engine.disarmCount, 0)
    }

    func testCaptureIsForceStoppedAtTheCap() async throws {
        let h = makeHarness()
        let (request, _) = try h.startCaptureWithAudio()

        h.clock.advance(300)
        h.host.tick()
        await h.host.stopTask?.value

        XCTAssertEqual(h.mailbox.consume(requestID: request.id, now: h.clock.now)?.text, "hello world")
        XCTAssertEqual(h.host.state.phase, .armed)
    }

    func testTickRefreshesTheHeartbeatSilently() {
        let h = makeHarness()
        var changes = 0
        h.host.onChange = { _ in changes += 1 }
        let postedBefore = h.signals.posted.count

        h.clock.advance(2)
        h.host.tick()

        XCTAssertEqual(h.store.readState().heartbeat, h.clock.now)
        XCTAssertEqual(h.signals.posted.count, postedBefore)
        XCTAssertEqual(changes, 0)
    }

    func testDisarmDuringCaptureKeepsTheAudioAndSaysSo() throws {
        let h = makeHarness()
        let request = try h.issueRequest()
        h.signals.fire(.startCapture)
        let audioURL = h.engine.lastBeginURL!

        h.host.disarm(message: "The mic was interrupted.")

        XCTAssertEqual(
            h.mailbox.consume(requestID: request.id, now: h.clock.now)?.errorMessage,
            "The mic was interrupted. Your words are saved in Scrawl."
        )
        XCTAssertEqual(h.host.state.phase, .idle)
        XCTAssertEqual(h.engine.cancelCount, 0, "disarm keeps audio, it does not cancel-and-delete")
        XCTAssertTrue(FileManager.default.fileExists(atPath: audioURL.path))
        XCTAssertEqual(h.signals.posted.last, .resultReady)
        XCTAssertEqual(h.host.unfinishedClips().count, 1)
    }

    func testLoadingPublishesAndHoldsStartUntilTheModelIsReady() throws {
        let h = makeHarness()
        h.host.engineIsLoading()
        XCTAssertEqual(h.host.state.phase, .loading)
        XCTAssertEqual(h.store.readState().phase, .loading)
        XCTAssertEqual(h.signals.posted.last, .stateChanged)

        try h.issueRequest()
        h.signals.fire(.startCapture)
        XCTAssertEqual(h.engine.beginCount, 0, "a start during loading must not begin a capture")

        h.host.engineDidArm()
        h.signals.fire(.startCapture)
        XCTAssertEqual(h.engine.beginCount, 1)
        XCTAssertEqual(h.host.state.phase, .capturing)
    }

    func testLoadingKeepsTheHeartbeatAndNeverIdlesOut() {
        let h = makeHarness()
        h.host.engineIsLoading()

        h.clock.advance(200)
        h.host.tick()

        XCTAssertEqual(h.host.state.phase, .loading)
        XCTAssertEqual(h.store.readState().heartbeat, h.clock.now)
    }

    func testDisarmWhileLoadingGoesIdleWithoutAResult() {
        let h = makeHarness()
        h.host.engineIsLoading()

        h.host.disarm(message: "The mic was turned off.")

        XCTAssertEqual(h.host.state.phase, .idle)
        XCTAssertEqual(h.engine.disarmCount, 1)
    }

    func testRetrySucceedsAndRemovesTheClip() async throws {
        let h = makeHarness()
        h.transcriber.error = ModelExploded()
        let (_, audio) = try h.startCaptureWithAudio()
        await h.host.stopCapture()
        XCTAssertTrue(FileManager.default.fileExists(atPath: audio.fileURL.path))
        h.transcriber.error = nil

        let clip = try XCTUnwrap(h.host.unfinishedClips().first)
        await h.host.retry(clip)

        XCTAssertEqual(h.host.unfinishedClips().count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audio.fileURL.path))
    }

    func testRecoverUnfinishedStopsAfterTheRetryLimit() async throws {
        let h = makeHarness()
        h.transcriber.error = ModelExploded()
        _ = try h.startCaptureWithAudio()
        await h.host.stopCapture()
        XCTAssertEqual(h.host.unfinishedClips().first?.attempts, 1)

        let outcomes1 = await h.host.recoverUnfinished()
        XCTAssertEqual(outcomes1.count, 1)
        XCTAssertEqual(h.host.unfinishedClips().first?.attempts, 2)

        let outcomes2 = await h.host.recoverUnfinished()
        XCTAssertEqual(outcomes2.count, 0, "attempts has reached autoRetryLimit")
    }

    func testDiscardClipRemovesItWithoutTranscribing() async throws {
        let h = makeHarness()
        h.transcriber.error = ModelExploded()
        let (_, audio) = try h.startCaptureWithAudio()
        await h.host.stopCapture()
        let clip = try XCTUnwrap(h.host.unfinishedClips().first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: audio.fileURL.path))

        h.host.discardClip(clip)

        XCTAssertEqual(h.host.unfinishedClips().count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audio.fileURL.path))
    }

    func testUnfinishedClipsExcludesTheActiveOne() throws {
        let h = makeHarness()
        try h.issueRequest()
        h.signals.fire(.startCapture)

        XCTAssertEqual(h.host.unfinishedClips().count, 0, "still recording, not unfinished yet")
    }

    func testTickUsesTheCurrentPolicysWording() {
        let h = makeHarness()
        h.host.policy = ArmedSessionPolicy(idleTimeout: 60, maxCaptureDuration: h.host.policy.maxCaptureDuration)

        h.clock.advance(60)
        h.host.tick()

        XCTAssertEqual(h.host.state.message, "Mic turned off after 1 minute idle.")
    }

    func testNoteActivityPostponesIdleDisarm() {
        let h = makeHarness()

        h.clock.advance(170)
        h.host.noteActivity()
        h.clock.advance(170)
        h.host.tick()
        XCTAssertEqual(h.host.state.phase, .armed)

        h.clock.advance(10)
        h.host.tick()
        XCTAssertEqual(h.host.state.phase, .idle)
    }

    func testDisarmSignalTurnsTheMicOff() {
        let h = makeHarness()

        h.signals.fire(.disarm)

        XCTAssertEqual(h.host.state.phase, .idle)
        XCTAssertEqual(h.host.state.message, "Mic turned off.")
        XCTAssertEqual(h.engine.disarmCount, 1)
    }

    func testDisarmSignalWhenAlreadyIdleDoesNothing() {
        let h = makeHarness()
        h.host.disarm()

        h.signals.fire(.disarm)

        XCTAssertEqual(h.engine.disarmCount, 1)
        XCTAssertNil(h.host.state.message)
    }

    func testIdleDeadlineFollowsActivityOnlyWhileArmed() throws {
        let h = makeHarness()
        XCTAssertEqual(h.host.idleDeadline, h.clock.now.addingTimeInterval(180))

        h.clock.advance(60)
        h.host.noteActivity()
        XCTAssertEqual(h.host.idleDeadline, h.clock.now.addingTimeInterval(180))

        _ = try h.startCaptureWithAudio()
        XCTAssertNil(h.host.idleDeadline)
    }

    func testStopHandsTheTranscriberTheHostApp() async throws {
        let h = makeHarness()
        _ = try h.startCaptureWithAudio(hostBundleID: "com.apple.MobileSMS")

        await h.host.stopCapture()

        XCTAssertEqual(h.transcriber.lastAudio?.hostBundleID, "com.apple.MobileSMS")
    }

    func testRetryHandsTheTranscriberTheHostApp() async throws {
        let h = makeHarness()
        h.transcriber.error = ModelExploded()
        _ = try h.startCaptureWithAudio(hostBundleID: "com.apple.mobilenotes")
        await h.host.stopCapture()
        h.transcriber.error = nil

        let clip = try XCTUnwrap(h.host.unfinishedClips().first)
        XCTAssertEqual(clip.hostBundleID, "com.apple.mobilenotes")
        await h.host.retry(clip)

        XCTAssertEqual(h.transcriber.lastAudio?.hostBundleID, "com.apple.mobilenotes")
    }
}
