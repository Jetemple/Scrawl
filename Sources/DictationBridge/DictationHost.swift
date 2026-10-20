import Foundation

public struct CapturedAudio: Equatable, Sendable {
    public var fileURL: URL
    public var duration: TimeInterval
    /// The app this dictation is for. The engine leaves it nil; the host fills it from the clip.
    public var hostBundleID: String?

    public init(fileURL: URL, duration: TimeInterval, hostBundleID: String? = nil) {
        self.fileURL = fileURL
        self.duration = duration
        self.hostBundleID = hostBundleID
    }
}

/// The microphone as the host sees it. The iOS app implements it with `AVAudioEngine`.
public protocol CaptureEngine: AnyObject {
    var isArmed: Bool { get }
    /// Records to exactly this file. The caller (the host) owns the URL's lifetime; the engine
    /// never deletes it itself except inside `cancelCapture()`.
    func beginCapture(to url: URL) throws
    /// Nil when nothing was recorded. Does not delete the file; the host does that once it no
    /// longer needs the audio (see `DictationTranscriber.keepsAudio(after:)`).
    func endCapture() -> CapturedAudio?
    /// Discards any capture in progress, deleting its file. A no-op when not capturing.
    func cancelCapture()
    func disarm()
    /// Stops listening but stays ready to `resume()`. Called when iOS interrupts the mic.
    func pause()
    /// Turns a paused mic back on. Throws when iOS won't allow it.
    func resume() throws
}

public protocol DictationTranscriber: AnyObject {
    func transcribe(_ audio: CapturedAudio) async throws -> String
    /// Whether the audio should be kept after this particular failure (so it can be retried),
    /// or discarded (e.g. genuinely no speech, so a retry would fail the same way). Transcribers
    /// that don't care can rely on the default, which keeps audio after every failure.
    func keepsAudio(after error: Error) -> Bool
}

public extension DictationTranscriber {
    func keepsAudio(after error: Error) -> Bool { true }
}

/// The container app's side of the bridge. Listens for keyboard signals, drives the capture
/// engine and transcriber, publishes `BridgeState`, and deposits results. Hardware-free, so the
/// whole phase machine is tested on the Mac with fakes.
@MainActor
public final class DictationHost {
    public static let autoRetryLimit = 2

    public private(set) var state: BridgeState = .idle
    public private(set) var stopTask: Task<Void, Never>?
    public var onChange: ((BridgeState) -> Void)?

    /// The clip id currently being recorded or transcribed, if any. `unfinishedClips()` excludes
    /// this one: it isn't unfinished, it's in progress.
    public private(set) var activeClipID: UUID?
    /// Clip ids a recovery pass is actively retrying, so the app can show a spinner per row.
    public private(set) var busyClips: Set<UUID> = []
    public private(set) var isRecovering = false

    private let engine: CaptureEngine
    private let transcriber: DictationTranscriber
    private let clips: PendingClips
    private let store: SharedStateStore
    private let mailbox: ResultMailbox
    private let signals: BridgeSignaling
    public var policy: ArmedSessionPolicy
    private let now: () -> Date
    private var lastActivity: Date
    private var isModelLoading = false
    /// Stops waiting for the model before they transcribe. Resumed with whether it is ready.
    private var modelWaiters: [CheckedContinuation<Bool, Never>] = []
    /// Why the mic is paused. Nil when it is not.
    private var pauseMessage: String?

    public init(
        engine: CaptureEngine,
        transcriber: DictationTranscriber,
        clips: PendingClips,
        store: SharedStateStore,
        mailbox: ResultMailbox,
        signals: BridgeSignaling,
        policy: ArmedSessionPolicy = ArmedSessionPolicy(),
        now: @escaping () -> Date = { Date() }
    ) {
        self.engine = engine
        self.transcriber = transcriber
        self.clips = clips
        self.store = store
        self.mailbox = mailbox
        self.signals = signals
        self.policy = policy
        self.now = now
        lastActivity = now()
    }

    /// Darwin notifications arrive on the main thread.
    public func startListening() {
        signals.observe(.startCapture) { [weak self] in
            MainActor.assumeIsolated { self?.startCapture() }
        }
        signals.observe(.stopCapture) { [weak self] in
            MainActor.assumeIsolated { self?.requestStop() }
        }
        signals.observe(.cancelCapture) { [weak self] in
            MainActor.assumeIsolated { self?.cancelCapture() }
        }
        signals.observe(.disarm) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.state.phase != .idle else { return }
                self.disarm(message: "Mic turned off.")
            }
        }
    }

    /// The mic is on and the speech model is ready. A dictation started while the model loaded
    /// keeps its phase; one waiting on the model starts transcribing. A paused mic stays paused.
    public func engineDidArm() {
        isModelLoading = false
        resumeModelWaiters(ready: true)
        guard !isPaused else { return }
        lastActivity = now()
        guard state.phase != .capturing, state.phase != .transcribing else { return }
        publish(phase: .armed)
    }

    /// The mic is on but the speech model is still loading (~20 s cold). Recording does not need
    /// the model, so `startCapture` works here too; a stop holds the clip until `engineDidArm()`.
    public func engineIsLoading() {
        lastActivity = now()
        isModelLoading = true
        pauseMessage = nil
        publish(phase: .loading)
    }

    /// True from `engineWasInterrupted` until the mic comes back or is turned off.
    public var isPaused: Bool {
        pauseMessage != nil
    }

    /// A call, Siri, or another app took the mic. It can come back, so the host waits in
    /// `.paused` instead of turning off. A capture in progress keeps its audio, as in `disarm`;
    /// a transcription already running finishes and delivers its text.
    public func engineWasInterrupted(message: String) {
        guard state.phase != .idle, !isPaused else { return }
        let interruptedRequestID = state.phase == .capturing ? state.requestID : nil
        if state.phase == .capturing {
            keepCaptureInProgress()
            activeClipID = nil
        }
        engine.pause()
        pauseMessage = message
        if let interruptedRequestID {
            deposit(requestID: interruptedRequestID, text: nil, error: message + " Your words are saved in Scrawl.")
        }
        if state.phase != .transcribing {
            publish(phase: .paused, message: message)
        }
        if interruptedRequestID != nil {
            signals.post(.resultReady)
        }
    }

    /// Turns a paused mic back on, unless it would have idled out by now or iOS refuses. The
    /// pause does not postpone the idle timeout.
    public func interruptionEnded() {
        guard isPaused else { return }
        guard now().timeIntervalSince(lastActivity) < policy.idleTimeout else {
            disarm(message: "Mic turned off after \(policy.idleTimeoutText) idle.")
            return
        }
        do {
            try engine.resume()
        } catch {
            disarm(message: "The mic couldn't turn back on. Open Scrawl to turn it on.")
            return
        }
        pauseMessage = nil
        guard state.phase == .paused else { return }
        publish(phase: restingPhase)
    }

    public func noteActivity() {
        lastActivity = now()
    }

    public func startCapture() {
        guard state.phase == .armed || state.phase == .loading, engine.isArmed,
              let request = store.readRequest() else { return }
        lastActivity = now()
        let clip = PendingClip(
            id: UUID(), requestID: request.id, createdAt: now(), duration: nil, attempts: 0, lastError: nil,
            hostBundleID: request.hostBundleID
        )
        do {
            try clips.save(clip)
            try engine.beginCapture(to: clips.audioURL(for: clip.id))
        } catch {
            clips.remove(clip.id)
            deposit(requestID: request.id, text: nil, error: "Couldn't start recording: \(describe(error))")
            signals.post(.resultReady)
            return
        }
        activeClipID = clip.id
        publish(phase: .capturing, requestID: request.id, captureStartedAt: now())
    }

    public func requestStop() {
        stopTask = Task { await self.stopCapture() }
    }

    public func stopCapture() async {
        guard state.phase == .capturing, let requestID = state.requestID, let clipID = activeClipID else { return }
        guard var audio = engine.endCapture() else {
            clips.remove(clipID)
            activeClipID = nil
            finish(requestID: requestID, text: nil, error: "No audio was captured.")
            return
        }
        if var clip = clips.clip(clipID) {
            clip.duration = audio.duration
            try? clips.save(clip)
            audio.hostBundleID = clip.hostBundleID
        }
        publish(phase: .transcribing, requestID: requestID)
        // A disarm while waiting keeps the clip and has already answered the request.
        guard await modelIsReady() else { return }
        let outcome = await transcribeClip(clipID, audio: audio, requestID: requestID)
        activeClipID = nil
        switch outcome {
        case let .text(text):
            finish(requestID: requestID, text: text, error: nil)
        case let .failed(message, kept):
            finish(requestID: requestID, text: nil, error: kept ? "\(message) Your words are saved in Scrawl." : message)
        case .skipped:
            finish(requestID: requestID, text: nil, error: "No audio was captured.")
        }
    }

    public func cancelCapture() {
        guard state.phase == .capturing else { return }
        engine.cancelCapture()
        if let activeClipID {
            clips.remove(activeClipID)
        }
        activeClipID = nil
        lastActivity = now()
        publish(phase: restingPhase)
    }

    /// Called once a second by the app.
    public func tick() {
        let current = now()
        if policy.shouldForceStop(phase: state.phase, captureStartedAt: state.captureStartedAt, now: current) {
            requestStop()
        } else if policy.shouldDisarm(phase: state.phase, lastActivity: lastActivity, now: current) {
            disarm(message: "Mic turned off after \(policy.idleTimeoutText) idle.")
        } else if state.phase != .idle {
            state.heartbeat = current
            try? store.writeState(state)
        }
    }

    /// Turns the mic off. A capture in progress, or a finished one still waiting for the model,
    /// keeps its audio (so it can be retried) instead of discarding it the way `cancelCapture()`
    /// does; the deposited message says so.
    public func disarm(message: String? = nil) {
        let isInterrupted = state.phase == .capturing || !modelWaiters.isEmpty
        let interruptedRequestID = isInterrupted ? state.requestID : nil
        keepCaptureInProgress()
        engine.disarm()
        activeClipID = nil
        isModelLoading = false
        pauseMessage = nil
        resumeModelWaiters(ready: false)
        if let interruptedRequestID {
            deposit(
                requestID: interruptedRequestID,
                text: nil,
                error: (message ?? "The mic was turned off.") + " Your words are saved in Scrawl."
            )
        }
        publish(phase: .idle, message: message)
        if interruptedRequestID != nil {
            signals.post(.resultReady)
        }
    }

    /// Every clip that finished recording (or was mid-transcription) but never reached a final
    /// result, excluding whichever clip is active right now.
    public func unfinishedClips() -> [PendingClip] {
        clips.all(now: now()).filter { $0.id != activeClipID }
    }

    /// When an armed or paused mic will turn itself off if nothing else happens. Nil otherwise.
    public var idleDeadline: Date? {
        guard state.phase == .armed || state.phase == .paused else { return nil }
        return lastActivity.addingTimeInterval(policy.idleTimeout)
    }

    /// Retries transcription for one unfinished clip. No-op if the clip's audio is missing or it
    /// is already being retried.
    public func retry(_ clip: PendingClip) async {
        guard !busyClips.contains(clip.id) else { return }
        let audioURL = clips.audioURL(for: clip.id)
        guard FileManager.default.fileExists(atPath: audioURL.path) else {
            clips.remove(clip.id)
            return
        }
        busyClips.insert(clip.id)
        defer { busyClips.remove(clip.id) }
        let audio = CapturedAudio(fileURL: audioURL, duration: clip.duration ?? 0, hostBundleID: clip.hostBundleID)
        _ = await transcribeClip(clip.id, audio: audio, requestID: nil)
    }

    public func discardClip(_ clip: PendingClip) {
        clips.remove(clip.id)
    }

    /// Retries every unfinished clip under `autoRetryLimit`, in order, oldest first. Called by the
    /// app once the mic is idle or newly armed, never mid-capture.
    public func recoverUnfinished() async -> [ClipOutcome] {
        isRecovering = true
        defer { isRecovering = false }
        var outcomes: [ClipOutcome] = []
        for clip in unfinishedClips() where clip.attempts < Self.autoRetryLimit {
            await retry(clip)
            if let latest = clips.clip(clip.id) {
                outcomes.append(.failed(latest.lastError ?? "Still not transcribed.", kept: true))
            } else {
                outcomes.append(.skipped)
            }
        }
        return outcomes
    }

    private func transcribeClip(_ clipID: UUID, audio: CapturedAudio, requestID: UUID?) async -> ClipOutcome {
        do {
            let text = try await transcriber.transcribe(audio)
            clips.remove(clipID)
            return .text(text)
        } catch {
            let keep = transcriber.keepsAudio(after: error)
            let message = describe(error)
            if keep, var clip = clips.clip(clipID) {
                clip.attempts += 1
                clip.lastError = message
                try? clips.save(clip)
            } else {
                clips.remove(clipID)
            }
            _ = requestID
            return .failed(message, kept: keep)
        }
    }

    private func finish(requestID: UUID, text: String?, error: String?) {
        deposit(requestID: requestID, text: text, error: error)
        lastActivity = now()
        publish(phase: restingPhase, message: error ?? pauseMessage)
        signals.post(.resultReady)
    }

    /// Where the mic sits between dictations.
    private var restingPhase: DictationPhase {
        guard !isPaused else { return .paused }
        guard engine.isArmed else { return .idle }
        return isModelLoading ? .loading : .armed
    }

    /// Ends a capture that is being cut short and records its length on the clip, so the audio
    /// can be transcribed later.
    private func keepCaptureInProgress() {
        guard state.phase == .capturing, let audio = engine.endCapture(), let clipID = activeClipID,
              var clip = clips.clip(clipID) else { return }
        clip.duration = audio.duration
        try? clips.save(clip)
    }

    /// True once the model can transcribe; false if the mic was turned off while waiting.
    private func modelIsReady() async -> Bool {
        guard isModelLoading else { return true }
        return await withCheckedContinuation { modelWaiters.append($0) }
    }

    private func resumeModelWaiters(ready: Bool) {
        let waiters = modelWaiters
        modelWaiters = []
        for waiter in waiters {
            waiter.resume(returning: ready)
        }
    }

    private func deposit(requestID: UUID, text: String?, error: String?) {
        try? mailbox.deposit(DictationResult(requestID: requestID, text: text, errorMessage: error, createdAt: now()))
    }

    private func publish(
        phase: DictationPhase,
        requestID: UUID? = nil,
        captureStartedAt: Date? = nil,
        message: String? = nil
    ) {
        state = BridgeState(
            phase: phase,
            heartbeat: now(),
            requestID: requestID,
            captureStartedAt: captureStartedAt,
            message: message
        )
        try? store.writeState(state)
        signals.post(.stateChanged)
        onChange?(state)
    }

    private func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }
}

/// The result of trying to turn one clip's audio into text.
public enum ClipOutcome: Equatable, Sendable {
    case text(String)
    case failed(String, kept: Bool)
    case skipped
}
