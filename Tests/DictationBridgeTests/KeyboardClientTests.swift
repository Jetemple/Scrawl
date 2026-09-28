import DictationBridge
import XCTest

private final class RecordingSignals: BridgeSignaling {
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

private final class ManualClock {
    var now = Date(timeIntervalSinceReferenceDate: 200_000)

    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}

@MainActor
private final class KeyboardHarness {
    let directory: URL
    let store: SharedStateStore
    let mailbox: ResultMailbox
    let signals: RecordingSignals
    let clock: ManualClock
    let client: KeyboardClient
    var fullAccess = true
    var textBeforeCursor: String?
    var inserted: [String] = []

    init(defaults: UserDefaults) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyboardClientTests-\(UUID().uuidString)", isDirectory: true)
        let signals = RecordingSignals()
        let clock = ManualClock()
        self.directory = directory
        self.signals = signals
        self.clock = clock
        store = SharedStateStore(directory: directory)
        mailbox = ResultMailbox(directory: directory)
        client = KeyboardClient(directory: directory, signals: signals, defaults: defaults, now: { clock.now })
        client.hasFullAccess = { [unowned self] in self.fullAccess }
        client.textBeforeCursor = { [unowned self] in self.textBeforeCursor }
        client.onInsert = { [unowned self] text in self.inserted.append(text) }
        client.startListening()
    }

    /// Writes what the app would publish, with a fresh heartbeat.
    func publish(_ phase: DictationPhase, requestID: UUID? = nil, message: String? = nil) throws {
        try store.writeState(BridgeState(
            phase: phase,
            heartbeat: clock.now,
            requestID: requestID,
            captureStartedAt: phase == .capturing ? clock.now : nil,
            message: message
        ))
    }

    func deposit(text: String?, error: String? = nil, for requestID: UUID) throws {
        try mailbox.deposit(DictationResult(requestID: requestID, text: text, errorMessage: error, createdAt: clock.now))
    }

    /// Armed app, visible keyboard, one tap: the state right after the keyboard asks to record.
    func tapToStart() throws -> UUID {
        try publish(.armed)
        client.becameVisible()
        XCTAssertEqual(client.tapMic(), .none)
        return try XCTUnwrap(client.pendingRequestID)
    }
}

@MainActor
final class KeyboardClientTests: XCTestCase {
    private func makeHarness() throws -> KeyboardHarness {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let harness = KeyboardHarness(defaults: defaults)
        let directory = harness.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return harness
    }

    func testWithoutFullAccessTheMicExplainsTheSetting() throws {
        let h = try makeHarness()
        h.fullAccess = false
        try h.publish(.armed)
        h.client.becameVisible()

        XCTAssertEqual(h.client.mode, .needsFullAccess)
        XCTAssertEqual(h.client.tapMic(), .none)
        XCTAssertEqual(
            h.client.statusText,
            "Turn on Allow Full Access in Settings > General > Keyboard > Keyboards > Scrawl."
        )
        XCTAssertEqual(h.signals.posted, [])
    }

    func testWithoutAnAppGroupTheKeyboardCantWork() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let client = KeyboardClient(directory: nil, signals: RecordingSignals(), defaults: defaults)
        client.hasFullAccess = { true }
        client.becameVisible()

        XCTAssertEqual(client.mode, .needsFullAccess)
        XCTAssertEqual(client.tapMic(), .none)
        XCTAssertEqual(client.statusText, "The keyboard can't reach the Scrawl app. Reinstall it from Xcode.")
    }

    func testWhenTheMicIsOffTheTapOpensTheAppAndShowsWhy() throws {
        let h = try makeHarness()
        try h.publish(.idle, message: "Mic turned off after 3 minutes idle.")
        h.client.becameVisible()

        XCTAssertEqual(h.client.mode, .needsArm)
        XCTAssertEqual(h.client.statusText, "Mic turned off after 3 minutes idle.")
        XCTAssertEqual(h.client.tapMic(), .openApp)
        XCTAssertEqual(h.signals.posted, [])
    }

    func testAFailedOpenLeavesInstructions() throws {
        let h = try makeHarness()
        h.client.becameVisible()
        XCTAssertEqual(h.client.tapMic(), .openApp)

        h.client.appDidNotOpen()

        XCTAssertEqual(h.client.statusText, "Open the Scrawl app and turn on the mic.")
    }

    func testTapWhenReadyWritesARequestAndPostsStart() throws {
        let h = try makeHarness()

        let requestID = try h.tapToStart()

        XCTAssertEqual(h.store.readRequest()?.id, requestID)
        XCTAssertEqual(h.signals.posted, [.startCapture])
    }

    func testRequestCarriesTheHostApp() throws {
        let h = try makeHarness()
        h.client.hostBundleID = { "com.apple.MobileSMS" }

        _ = try h.tapToStart()

        XCTAssertEqual(h.store.readRequest()?.hostBundleID, "com.apple.MobileSMS")
    }

    func testSecondTapBeforeTheAppAnswersStops() throws {
        let h = try makeHarness()
        _ = try h.tapToStart()

        XCTAssertEqual(h.client.tapMic(), .none)

        XCTAssertEqual(h.signals.posted, [.startCapture, .stopCapture])
    }

    func testTapWhileCapturingStops() throws {
        let h = try makeHarness()
        let requestID = try h.tapToStart()
        try h.publish(.capturing, requestID: requestID)
        h.signals.fire(.stateChanged)
        XCTAssertEqual(h.client.mode, .capturing(startedAt: h.clock.now))

        _ = h.client.tapMic()

        XCTAssertEqual(h.signals.posted.last, .stopCapture)
    }

    func testTapWhileTranscribingDoesNothing() throws {
        let h = try makeHarness()
        let requestID = try h.tapToStart()
        try h.publish(.transcribing, requestID: requestID)
        h.signals.fire(.stateChanged)

        _ = h.client.tapMic()

        XCTAssertEqual(h.signals.posted, [.startCapture])
    }

    func testResultIsInsertedOnceWithSpacing() throws {
        let h = try makeHarness()
        let requestID = try h.tapToStart()
        h.textBeforeCursor = "Hello"
        try h.deposit(text: "world.", for: requestID)
        try h.publish(.armed)

        h.signals.fire(.resultReady)
        h.signals.fire(.resultReady)
        h.client.refresh()

        XCTAssertEqual(h.inserted, [" world."])
        XCTAssertNil(h.client.pendingRequestID)
        XCTAssertNil(h.client.statusText)
    }

    func testErrorResultBecomesTheStatus() throws {
        let h = try makeHarness()
        let requestID = try h.tapToStart()
        try h.deposit(text: nil, error: "No audio was captured.", for: requestID)

        h.signals.fire(.resultReady)

        XCTAssertEqual(h.inserted, [])
        XCTAssertEqual(h.client.statusText, "No audio was captured.")
        XCTAssertNil(h.client.pendingRequestID)
    }

    func testResultForAnotherRequestIsIgnored() throws {
        let h = try makeHarness()
        let requestID = try h.tapToStart()
        try h.deposit(text: "not mine", for: UUID())

        h.signals.fire(.resultReady)

        XCTAssertEqual(h.inserted, [])
        XCTAssertEqual(h.client.pendingRequestID, requestID)
    }

    func testUnansweredStartGivesUpAfterTheTimeout() throws {
        let h = try makeHarness()
        _ = try h.tapToStart()

        h.clock.advance(KeyboardClient.startTimeout - 0.1)
        h.client.refresh()
        XCTAssertNotNil(h.client.pendingRequestID)

        h.clock.advance(0.2)
        h.client.refresh()
        XCTAssertNil(h.client.pendingRequestID)
        XCTAssertEqual(h.client.statusText, "Scrawl didn't respond. Try again.")
    }

    func testLastRequestFailedTracksTimeoutAndClearsOnNextPress() throws {
        let h = try makeHarness()
        _ = try h.tapToStart()
        XCTAssertFalse(h.client.lastRequestFailed)

        h.clock.advance(KeyboardClient.startTimeout - 0.1)
        h.client.refresh()
        XCTAssertFalse(h.client.lastRequestFailed)

        h.clock.advance(0.2)
        h.client.refresh()
        XCTAssertTrue(h.client.lastRequestFailed)

        h.client.pressMic()
        XCTAssertFalse(h.client.lastRequestFailed)
    }

    func testNoTimeoutOnceTheAppHasTheRequest() throws {
        let h = try makeHarness()
        let requestID = try h.tapToStart()

        h.clock.advance(45)
        try h.publish(.capturing, requestID: requestID)
        h.client.refresh()

        XCTAssertEqual(h.client.pendingRequestID, requestID)
        XCTAssertNil(h.client.statusText)
    }

    func testCancelPostsCancelAndDropsTheRequest() throws {
        let h = try makeHarness()
        let requestID = try h.tapToStart()
        try h.publish(.capturing, requestID: requestID)
        h.signals.fire(.stateChanged)

        h.client.cancel()

        XCTAssertEqual(h.signals.posted.last, .cancelCapture)
        XCTAssertNil(h.client.pendingRequestID)
    }

    func testHidingMidRecordingStopsItSoTheWordsReachRecent() throws {
        let h = try makeHarness()
        _ = try h.tapToStart()

        h.client.becameHidden()

        XCTAssertEqual(h.signals.posted, [.startCapture, .cancelCapture])
        XCTAssertNil(h.client.pendingRequestID)
    }

    func testHidingMidTranscriptionDropsTheResultForThisField() throws {
        let h = try makeHarness()
        let requestID = try h.tapToStart()
        try h.publish(.transcribing, requestID: requestID)
        h.signals.fire(.stateChanged)

        h.client.becameHidden()
        try h.deposit(text: "late text", for: requestID)
        h.client.becameVisible()

        XCTAssertEqual(h.signals.posted, [.startCapture])
        XCTAssertEqual(h.inserted, [])
    }

    func testReturningAfterArmingStartsRecordingWithoutASecondTap() throws {
        let h = try makeHarness()
        h.client.becameVisible()
        XCTAssertEqual(h.client.tapMic(), .openApp)
        h.client.becameHidden()

        h.clock.advance(4)
        try h.publish(.armed)
        h.signals.fire(.stateChanged)
        XCTAssertEqual(h.signals.posted, [], "must not record while the keyboard is hidden")

        h.client.becameVisible()

        XCTAssertEqual(h.signals.posted, [.startCapture])
        XCTAssertNotNil(h.client.pendingRequestID)
    }

    func testArmIntentWaitsForTheAppWhileVisible() throws {
        let h = try makeHarness()
        h.client.becameVisible()
        XCTAssertEqual(h.client.tapMic(), .openApp)
        h.client.becameHidden()
        h.client.becameVisible()
        XCTAssertEqual(h.signals.posted, [])

        try h.publish(.armed)
        h.signals.fire(.stateChanged)

        XCTAssertEqual(h.signals.posted, [.startCapture])
    }

    func testLoadingShowsWithoutOpeningTheApp() throws {
        let h = try makeHarness()
        try h.publish(.loading)
        h.client.becameVisible()

        XCTAssertEqual(h.client.mode, .loading)
        XCTAssertEqual(
            h.client.statusText,
            "Optimizing speech model. First launch after an update can take about 20 seconds."
        )
        XCTAssertEqual(h.client.tapMic(), .none)
        XCTAssertEqual(h.client.statusText, "Recording starts when the model is ready.")
        XCTAssertEqual(h.signals.posted, [])
    }

    func testATapWhileLoadingRecordsOnceArmed() throws {
        let h = try makeHarness()
        try h.publish(.loading)
        h.client.becameVisible()
        XCTAssertEqual(h.client.tapMic(), .none)

        h.clock.advance(20)
        try h.publish(.armed)
        h.signals.fire(.stateChanged)

        XCTAssertEqual(h.signals.posted, [.startCapture])
        XCTAssertNil(h.client.statusText)
    }

    func testReturningDuringALoadStartsRecordingWhenReady() throws {
        let h = try makeHarness()
        h.client.becameVisible()
        XCTAssertEqual(h.client.tapMic(), .openApp)
        h.client.becameHidden()

        h.clock.advance(2)
        try h.publish(.loading)
        h.client.becameVisible()
        XCTAssertEqual(h.client.mode, .loading)
        XCTAssertEqual(h.signals.posted, [])

        h.clock.advance(20)
        try h.publish(.armed)
        h.signals.fire(.stateChanged)

        XCTAssertEqual(h.signals.posted, [.startCapture])
    }

    func testPressStartsRecordingAtOnceWhenReady() throws {
        let h = try makeHarness()
        try h.publish(.armed)
        h.client.becameVisible()

        h.client.pressMic()

        XCTAssertNotNil(h.client.pendingRequestID)
        XCTAssertEqual(h.signals.posted, [.startCapture])
    }

    func testHoldThenReleaseStopsIt() throws {
        let h = try makeHarness()
        try h.publish(.armed)
        h.client.becameVisible()
        h.client.pressMic()

        h.clock.advance(KeyboardClient.holdThreshold + 0.1)
        XCTAssertEqual(h.client.releaseMic(), .none)

        XCTAssertEqual(h.signals.posted, [.startCapture, .stopCapture])
    }

    func testQuickTapKeepsRecordingUntilTheNextTap() throws {
        let h = try makeHarness()
        try h.publish(.armed)
        h.client.becameVisible()
        h.client.pressMic()

        XCTAssertEqual(h.client.releaseMic(), .none, "a quick tap should not stop what it just started")
        XCTAssertEqual(h.signals.posted, [.startCapture])

        try h.publish(.capturing, requestID: h.client.pendingRequestID)
        h.signals.fire(.stateChanged)
        h.client.pressMic()
        XCTAssertEqual(h.client.releaseMic(), .none)

        XCTAssertEqual(h.signals.posted, [.startCapture, .stopCapture])
    }

    func testReleaseWithoutAPressDoesNothing() throws {
        let h = try makeHarness()

        XCTAssertEqual(h.client.releaseMic(), .none)
        XCTAssertEqual(h.signals.posted, [])
    }

    func testPressWhenOffOpensTheAppOnRelease() throws {
        let h = try makeHarness()
        h.client.becameVisible()

        h.client.pressMic()
        XCTAssertEqual(h.client.releaseMic(), .openApp)
    }

    func testHoldWhileLoadingQueues() throws {
        let h = try makeHarness()
        try h.publish(.loading)
        h.client.becameVisible()

        h.client.pressMic()
        XCTAssertEqual(h.client.releaseMic(), .none)
        XCTAssertEqual(h.client.statusText, "Recording starts when the model is ready.")
        XCTAssertEqual(h.signals.posted, [])
    }

    func testAbandonedHoldStopsRecording() throws {
        let h = try makeHarness()
        try h.publish(.armed)
        h.client.becameVisible()
        h.client.pressMic()

        h.clock.advance(KeyboardClient.holdThreshold + 0.1)
        h.client.abandonPress()

        XCTAssertEqual(h.signals.posted, [.startCapture, .stopCapture])
    }

    func testAbandonedPressWhenOffDoesNothing() throws {
        let h = try makeHarness()
        h.client.becameVisible()

        h.client.pressMic()
        h.client.abandonPress()

        XCTAssertEqual(h.signals.posted, [])
    }

    func testHidingDuringAHoldForgetsThePress() throws {
        let h = try makeHarness()
        try h.publish(.armed)
        h.client.becameVisible()
        h.client.pressMic()

        h.client.becameHidden()

        XCTAssertEqual(h.client.releaseMic(), .none, "the press was forgotten, not just the pending request")
        XCTAssertEqual(h.signals.posted, [.startCapture, .cancelCapture])
    }

    func testArmIntentExpires() throws {
        let h = try makeHarness()
        h.client.becameVisible()
        XCTAssertEqual(h.client.tapMic(), .openApp)
        h.client.becameHidden()

        h.clock.advance(KeyboardClient.armIntentWindow + 1)
        try h.publish(.armed)
        h.client.becameVisible()

        XCTAssertEqual(h.signals.posted, [])
        XCTAssertEqual(h.client.mode, .ready)
    }
}
