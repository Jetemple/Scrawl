import DictationBridge
import XCTest

private final class FakeEngine: CaptureEngine {
    var isArmed = true
    var beginError: Error?
    var capturedAudio: CapturedAudio?
    private(set) var beginCount = 0
    private(set) var cancelCount = 0
    private(set) var disarmCount = 0

    func beginCapture() throws {
        beginCount += 1
        if let beginError { throw beginError }
    }

    func endCapture() -> CapturedAudio? {
        capturedAudio
    }

    func cancelCapture() {
        cancelCount += 1
    }

    func disarm() {
        disarmCount += 1
        isArmed = false
    }
}

private final class FakeTranscriber: DictationTranscriber {
    var text = "hello world"
    var error: Error?
    private(set) var fileExistedDuringTranscription: Bool?

    func transcribe(_ audio: CapturedAudio) async throws -> String {
        fileExistedDuringTranscription = FileManager.default.fileExists(atPath: audio.fileURL.path)
        if let error { throw error }
        return text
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
        "model exploded"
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
        let host = DictationHost(
            engine: engine,
            transcriber: transcriber,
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
        self.host = host
        host.startListening()
        host.engineDidArm()
    }

    @discardableResult
    func issueRequest() throws -> BridgeRequest {
        let request = BridgeRequest(issuedAt: clock.now)
        try store.writeRequest(request)
        return request
    }

    func makeAudioFile() throws -> CapturedAudio {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("capture-\(UUID().uuidString).caf")
        try Data([0, 1, 2, 3]).write(to: url)
        return CapturedAudio(fileURL: url, duration: 2.5)
    }

    func startCaptureWithAudio() throws -> (request: BridgeRequest, audio: CapturedAudio) {
        let request = try issueRequest()
        signals.fire(.startCapture)
        let audio = try makeAudioFile()
        engine.capturedAudio = audio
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

    func testTranscriptionFailureDepositsTheErrorAndStillDeletesTheAudio() async throws {
        let h = makeHarness()
        h.transcriber.error = ModelExploded()
        let (request, audio) = try h.startCaptureWithAudio()

        await h.host.stopCapture()

        let result = h.mailbox.consume(requestID: request.id, now: h.clock.now)
        XCTAssertNil(result?.text)
        XCTAssertEqual(result?.errorMessage, "model exploded")
        XCTAssertEqual(h.host.state.message, "model exploded")
        XCTAssertEqual(h.host.state.phase, .armed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audio.fileURL.path))
    }

    func testMissingAudioDepositsAnError() async throws {
        let h = makeHarness()
        let request = try h.issueRequest()
        h.signals.fire(.startCapture)
        h.engine.capturedAudio = nil

        await h.host.stopCapture()

        XCTAssertEqual(
            h.mailbox.consume(requestID: request.id, now: h.clock.now)?.errorMessage,
            "No audio was captured."
        )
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

    func testDisarmDuringCaptureDepositsAnError() throws {
        let h = makeHarness()
        let request = try h.issueRequest()
        h.signals.fire(.startCapture)

        h.host.disarm(message: "The mic was interrupted.")

        XCTAssertEqual(
            h.mailbox.consume(requestID: request.id, now: h.clock.now)?.errorMessage,
            "The mic was interrupted."
        )
        XCTAssertEqual(h.host.state.phase, .idle)
        XCTAssertEqual(h.engine.cancelCount, 1)
        XCTAssertEqual(h.signals.posted.last, .resultReady)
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
}
