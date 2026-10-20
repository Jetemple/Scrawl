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
    var textAfterCursor: String?
    var inserted: [String] = []
    var deleted: [Int] = []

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
        client.textAfterCursor = { [unowned self] in self.textAfterCursor }
        client.onInsert = { [unowned self] text in self.inserted.append(text) }
        client.onDelete = { [unowned self] count in self.deleted.append(count) }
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
    fileprivate func makeHarness() throws -> KeyboardHarness {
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

    func testHidingMidRecordingKeepsRecording() throws {
        let h = try makeHarness()
        _ = try h.tapToStart()

        h.client.becameHidden()

        XCTAssertEqual(h.signals.posted, [.startCapture])
        XCTAssertNil(h.client.pendingRequestID)
    }

    func testAKeyboardThatComesBackTakesOverTheRecording() throws {
        let h = try makeHarness()
        let requestID = try h.tapToStart()
        try h.publish(.capturing, requestID: requestID)
        h.client.becameHidden()

        h.clock.advance(30)
        try h.publish(.capturing, requestID: requestID)
        h.client.becameVisible()
        XCTAssertEqual(h.client.pendingRequestID, requestID)
        XCTAssertEqual(h.client.tapMic(), .none)
        try h.deposit(text: "still here", for: requestID)
        try h.publish(.armed)
        h.signals.fire(.resultReady)

        XCTAssertEqual(h.signals.posted, [.startCapture, .stopCapture])
        XCTAssertEqual(h.inserted, ["still here"])
        XCTAssertNil(h.client.statusText)
    }

    func testAHiddenKeyboardDoesNotTakeOverTheRecording() throws {
        let h = try makeHarness()
        let requestID = try h.tapToStart()
        h.client.becameHidden()

        try h.publish(.capturing, requestID: requestID)
        h.signals.fire(.stateChanged)

        XCTAssertNil(h.client.pendingRequestID)
    }

    /// Stopped from the Live Activity or by the time cap: nobody was looking at a field.
    func testARecordingThatEndsWhileHiddenOnlyReachesRecent() throws {
        let h = try makeHarness()
        let requestID = try h.tapToStart()
        try h.publish(.capturing, requestID: requestID)
        h.client.becameHidden()

        try h.publish(.transcribing, requestID: requestID)
        try h.deposit(text: "for Recent", for: requestID)
        try h.publish(.armed)
        h.client.becameVisible()

        XCTAssertEqual(h.inserted, [])
        XCTAssertNil(h.client.pendingRequestID)
    }

    /// The app hears the cancel a moment later, so the next refresh can still read `capturing`.
    func testACancelledRecordingIsNotTakenBack() throws {
        let h = try makeHarness()
        let requestID = try h.tapToStart()
        try h.publish(.capturing, requestID: requestID)
        h.signals.fire(.stateChanged)

        h.client.cancel()
        h.client.refresh()
        h.clock.advance(KeyboardClient.startTimeout + 1)
        try h.publish(.armed)
        h.client.refresh()

        XCTAssertNil(h.client.pendingRequestID)
        XCTAssertNil(h.client.statusText)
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

    /// The app can answer before iOS tells the keyboard it left the screen. The recording that
    /// starts then is cancelled by the late `becameHidden`, and has to start again on the way back.
    func testAutoStartCutOffByTheTripBackStartsAgain() throws {
        let h = try makeHarness()
        h.client.becameVisible()
        XCTAssertEqual(h.client.tapMic(), .openApp)
        try h.publish(.loading)
        h.signals.fire(.stateChanged)
        XCTAssertEqual(h.signals.posted, [.startCapture])

        h.clock.advance(1)
        h.client.becameHidden()
        try h.publish(.armed)
        h.client.becameVisible()

        XCTAssertEqual(h.signals.posted, [.startCapture, .cancelCapture, .startCapture])
        XCTAssertNotNil(h.client.pendingRequestID)
    }

    func testAnAutoStartTheUserStoppedDoesNotStartAgain() throws {
        let h = try makeHarness()
        h.client.becameVisible()
        XCTAssertEqual(h.client.tapMic(), .openApp)
        h.client.becameHidden()
        try h.publish(.armed)
        h.client.becameVisible()
        let requestID = try XCTUnwrap(h.client.pendingRequestID)
        try h.publish(.capturing, requestID: requestID)
        XCTAssertEqual(h.client.tapMic(), .none)

        h.client.becameHidden()
        try h.publish(.armed)
        h.client.becameVisible()

        XCTAssertEqual(h.signals.posted, [.startCapture, .stopCapture])
    }

    /// Leaving the keyboard well into a recording is Jack walking away, not the app switch.
    func testWalkingAwayFromAnAutoStartedRecordingDoesNotStartAgain() throws {
        let h = try makeHarness()
        h.client.becameVisible()
        XCTAssertEqual(h.client.tapMic(), .openApp)
        h.client.becameHidden()
        try h.publish(.armed)
        h.client.becameVisible()
        let requestID = try XCTUnwrap(h.client.pendingRequestID)
        try h.publish(.capturing, requestID: requestID)

        h.clock.advance(KeyboardClient.autoStartRetryWindow + 1)
        h.client.becameHidden()
        try h.publish(.armed)
        h.client.becameVisible()

        XCTAssertEqual(h.signals.posted, [.startCapture])
    }

    func testAutoStartCutOffStillExpiresFromTheFirstTap() throws {
        let h = try makeHarness()
        h.client.becameVisible()
        XCTAssertEqual(h.client.tapMic(), .openApp)
        try h.publish(.loading)
        h.signals.fire(.stateChanged)
        h.client.becameHidden()

        h.clock.advance(KeyboardClient.armIntentWindow + 1)
        try h.publish(.armed)
        h.client.becameVisible()

        XCTAssertEqual(h.signals.posted, [.startCapture, .cancelCapture])
    }

    func testLoadingExplainsTheWaitWithoutOpeningTheApp() throws {
        let h = try makeHarness()
        try h.publish(.loading)
        h.client.becameVisible()

        XCTAssertEqual(h.client.mode, .loading)
        XCTAssertNotNil(h.client.statusText)
        XCTAssertEqual(h.signals.posted, [])
    }

    func testATapWhileLoadingStartsRecording() throws {
        let h = try makeHarness()
        try h.publish(.loading)
        h.client.becameVisible()

        XCTAssertEqual(h.client.tapMic(), .none)

        XCTAssertEqual(h.signals.posted, [.startCapture])
        XCTAssertNotNil(h.client.pendingRequestID)
    }

    func testASecondTapWhileLoadingStopsTheRecording() throws {
        let h = try makeHarness()
        try h.publish(.loading)
        h.client.becameVisible()
        XCTAssertEqual(h.client.tapMic(), .none)

        XCTAssertEqual(h.client.tapMic(), .none)

        XCTAssertEqual(h.signals.posted, [.startCapture, .stopCapture])
    }

    func testReturningDuringALoadStartsRecordingWithoutASecondTap() throws {
        let h = try makeHarness()
        h.client.becameVisible()
        XCTAssertEqual(h.client.tapMic(), .openApp)
        h.client.becameHidden()

        h.clock.advance(2)
        try h.publish(.loading)
        h.signals.fire(.stateChanged)
        XCTAssertEqual(h.signals.posted, [], "must not record while the keyboard is hidden")

        h.client.becameVisible()

        XCTAssertEqual(h.signals.posted, [.startCapture])
        XCTAssertNotNil(h.client.pendingRequestID)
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

    func testHoldWhileLoadingRecordsUntilRelease() throws {
        let h = try makeHarness()
        try h.publish(.loading)
        h.client.becameVisible()

        h.client.pressMic()
        XCTAssertEqual(h.signals.posted, [.startCapture])

        h.clock.advance(KeyboardClient.holdThreshold + 0.1)
        XCTAssertEqual(h.client.releaseMic(), .none)

        XCTAssertEqual(h.signals.posted, [.startCapture, .stopCapture])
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

    /// Jack can't let go of a key that's gone, so the hold would turn into hands-free recording.
    func testHidingDuringAHoldCancelsTheRecordingOnceTheAppHasIt() throws {
        let h = try makeHarness()
        try h.publish(.armed)
        h.client.becameVisible()
        h.client.pressMic()
        let requestID = try XCTUnwrap(h.client.pendingRequestID)
        try h.publish(.capturing, requestID: requestID)
        h.signals.fire(.stateChanged)
        h.clock.advance(KeyboardClient.holdThreshold + 1)

        h.client.becameHidden()
        h.client.becameVisible()

        XCTAssertEqual(h.signals.posted, [.startCapture, .cancelCapture])
        XCTAssertNil(h.client.pendingRequestID, "a returning keyboard must not take the cancelled hold back")
    }

    /// A quick tap is hands-free, and hands-free keeps recording when the keyboard goes away.
    func testHidingAfterAQuickTapKeepsRecording() throws {
        let h = try makeHarness()
        try h.publish(.armed)
        h.client.becameVisible()
        h.client.pressMic()
        XCTAssertEqual(h.client.releaseMic(), .none)
        let requestID = try XCTUnwrap(h.client.pendingRequestID)
        try h.publish(.capturing, requestID: requestID)
        h.signals.fire(.stateChanged)

        h.client.becameHidden()

        XCTAssertEqual(h.signals.posted, [.startCapture])
        XCTAssertNil(h.client.pendingRequestID)
    }

    func testHidingDuringAHoldThatIsAlreadyTranscribingKeepsTheWords() throws {
        let h = try makeHarness()
        try h.publish(.armed)
        h.client.becameVisible()
        h.client.pressMic()
        let requestID = try XCTUnwrap(h.client.pendingRequestID)
        // Stopped by the time cap while the finger was still down.
        try h.publish(.transcribing, requestID: requestID)
        h.signals.fire(.stateChanged)

        h.client.becameHidden()
        try h.deposit(text: "for Recent", for: requestID)
        try h.publish(.armed)
        h.client.becameVisible()

        XCTAssertEqual(h.signals.posted, [.startCapture])
        XCTAssertEqual(h.inserted, [])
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

/// The undo key: taking the last dictation back out of the field.
extension KeyboardClientTests {
    /// A dictation delivered into a field that already held `before`. Leaves the field as the
    /// keyboard would see it afterwards.
    private func dictate(_ text: String, after before: String = "", in h: KeyboardHarness) throws {
        let requestID = try h.tapToStart()
        h.textBeforeCursor = before
        try h.deposit(text: text, for: requestID)
        try h.publish(.armed)
        h.signals.fire(.resultReady)
        h.textBeforeCursor = before + (h.inserted.last ?? "")
    }

    func testThereIsNothingToUndoBeforeADictation() throws {
        let h = try makeHarness()
        try h.publish(.armed)
        h.client.becameVisible()
        h.textBeforeCursor = "hello there."

        XCTAssertFalse(h.client.canUndoInsertion)
        h.client.undoInsertion()
        XCTAssertEqual(h.deleted, [])
    }

    func testUndoDeletesTheDictationAndTheSpaceTheKeyboardAdded() throws {
        let h = try makeHarness()
        try dictate("hello there.", after: "Hi", in: h)
        XCTAssertEqual(h.inserted, [" hello there."])

        XCTAssertTrue(h.client.canUndoInsertion)
        h.client.undoInsertion()

        XCTAssertEqual(h.deleted, [13])
    }

    func testUndoWorksOnce() throws {
        let h = try makeHarness()
        try dictate("hello there.", in: h)
        h.client.undoInsertion()

        // The same words are before the cursor again, typed some other way.
        XCTAssertFalse(h.client.canUndoInsertion)
        h.client.undoInsertion()
        XCTAssertEqual(h.deleted, [12])
    }

    func testUndoIsOffOnceTheFieldNoLongerEndsWithTheDictation() throws {
        let h = try makeHarness()
        try dictate("hello there.", in: h)
        h.textBeforeCursor = "hello there. "

        XCTAssertFalse(h.client.canUndoInsertion)
        h.client.undoInsertion()
        XCTAssertEqual(h.deleted, [])
    }

    func testUndoComesBackWhenTheExtraTextIsDeleted() throws {
        let h = try makeHarness()
        try dictate("hello there.", in: h)
        h.textBeforeCursor = "hello there. "
        XCTAssertFalse(h.client.canUndoInsertion)

        h.textBeforeCursor = "hello there."

        XCTAssertTrue(h.client.canUndoInsertion)
    }

    /// The field reports only the last sentence, and that can't tell the dictation apart from a
    /// copy of its ending Jack typed or left behind after editing.
    func testUndoIsOffWhenTheFieldShowsOnlyTheEndOfTheDictation() throws {
        let h = try makeHarness()
        try dictate("First sentence. Second sentence.", in: h)
        h.textBeforeCursor = " Second sentence."

        XCTAssertFalse(h.client.canUndoInsertion)
        h.client.undoInsertion()
        XCTAssertEqual(h.deleted, [])
    }

    func testUndoIsOffAfterTheDictationIsEditedDownToItsEnding() throws {
        let h = try makeHarness()
        try dictate("First sentence. Second sentence.", after: "Dear Sam,", in: h)
        h.textBeforeCursor = "Dear Sam, sentence."

        XCTAssertFalse(h.client.canUndoInsertion)
        h.client.undoInsertion()
        XCTAssertEqual(h.deleted, [])
    }

    /// The text before the cursor matches, but it's an earlier copy, not the dictation.
    func testUndoIsOffOnceTheCursorMovesToAnEarlierCopyOfTheDictation() throws {
        let h = try makeHarness()
        try dictate("Thanks.", after: "Thanks.", in: h)
        XCTAssertTrue(h.client.canUndoInsertion)

        h.textBeforeCursor = "Thanks."
        h.textAfterCursor = " Thanks."

        XCTAssertFalse(h.client.canUndoInsertion)
        h.client.undoInsertion()
        XCTAssertEqual(h.deleted, [])
    }

    func testUndoStillWorksWithTextAfterTheCursor() throws {
        let h = try makeHarness()
        h.textAfterCursor = " Love, Jack"
        try dictate("See you soon.", after: "Hi Sam.", in: h)

        XCTAssertTrue(h.client.canUndoInsertion)
        h.client.undoInsertion()
        XCTAssertEqual(h.deleted, [14])
    }

    func testUndoDeletesAWholeEmojiWithOneDelete() throws {
        let h = try makeHarness()
        try dictate("café 👍🏽", in: h)

        h.client.undoInsertion()

        XCTAssertEqual(h.deleted, [6])
    }

    func testHidingTheKeyboardForgetsTheUndo() throws {
        let h = try makeHarness()
        try dictate("hello there.", in: h)

        h.client.becameHidden()
        h.client.becameVisible()

        // The keyboard may be in a different field now, even one that ends the same way.
        XCTAssertFalse(h.client.canUndoInsertion)
    }

    func testAFailedDictationLeavesTheEarlierOneUndoable() throws {
        let h = try makeHarness()
        try dictate("hello there.", in: h)
        XCTAssertEqual(h.client.tapMic(), .none)
        let requestID = try XCTUnwrap(h.client.pendingRequestID)
        try h.deposit(text: nil, error: "No speech was heard.", for: requestID)
        h.signals.fire(.resultReady)

        XCTAssertTrue(h.client.canUndoInsertion)
    }

    func testUndoTakesBackOnlyTheLatestDictation() throws {
        let h = try makeHarness()
        try dictate("hello there.", in: h)
        try dictate("How are you?", after: "hello there.", in: h)
        XCTAssertEqual(h.inserted, ["hello there.", " How are you?"])

        h.client.undoInsertion()

        XCTAssertEqual(h.deleted, [13])
    }

    func testUndoTellsTheKeyboardToRedraw() throws {
        let h = try makeHarness()
        try dictate("hello there.", in: h)
        var changes = 0
        h.client.onChange = { changes += 1 }

        h.client.undoInsertion()

        XCTAssertEqual(changes, 1)
    }
}
