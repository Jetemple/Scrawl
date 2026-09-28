import Foundation

public struct CapturedAudio: Equatable, Sendable {
    public var fileURL: URL
    public var duration: TimeInterval

    public init(fileURL: URL, duration: TimeInterval) {
        self.fileURL = fileURL
        self.duration = duration
    }
}

/// The microphone as the host sees it. The iOS app implements it with `AVAudioEngine`.
public protocol CaptureEngine: AnyObject {
    var isArmed: Bool { get }
    func beginCapture() throws
    /// Nil when nothing was recorded.
    func endCapture() -> CapturedAudio?
    /// Discards any capture in progress. A no-op when not capturing.
    func cancelCapture()
    func disarm()
}

public protocol DictationTranscriber: AnyObject {
    func transcribe(_ audio: CapturedAudio) async throws -> String
}

/// The container app's side of the bridge. Listens for keyboard signals, drives the capture
/// engine and transcriber, publishes `BridgeState`, and deposits results. Hardware-free, so the
/// whole phase machine is tested on the Mac with fakes.
@MainActor
public final class DictationHost {
    public private(set) var state: BridgeState = .idle
    public private(set) var stopTask: Task<Void, Never>?
    public var onChange: ((BridgeState) -> Void)?

    private let engine: CaptureEngine
    private let transcriber: DictationTranscriber
    private let store: SharedStateStore
    private let mailbox: ResultMailbox
    private let signals: BridgeSignaling
    private let policy: ArmedSessionPolicy
    private let now: () -> Date
    private var lastActivity: Date

    public init(
        engine: CaptureEngine,
        transcriber: DictationTranscriber,
        store: SharedStateStore,
        mailbox: ResultMailbox,
        signals: BridgeSignaling,
        policy: ArmedSessionPolicy = ArmedSessionPolicy(),
        now: @escaping () -> Date = { Date() }
    ) {
        self.engine = engine
        self.transcriber = transcriber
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
    }

    public func engineDidArm() {
        lastActivity = now()
        publish(phase: .armed)
    }

    /// The mic is on but the speech model is still loading (~20 s cold). `startCapture` ignores
    /// requests until `engineDidArm()` publishes `.armed`; a tap that lands during this window is
    /// the keyboard's job to queue (see `KeyboardClient.tapMic()`).
    public func engineIsLoading() {
        lastActivity = now()
        publish(phase: .loading)
    }

    public func noteActivity() {
        lastActivity = now()
    }

    public func startCapture() {
        guard state.phase == .armed, engine.isArmed, let request = store.readRequest() else { return }
        lastActivity = now()
        do {
            try engine.beginCapture()
        } catch {
            deposit(requestID: request.id, text: nil, error: "Couldn't start recording: \(describe(error))")
            signals.post(.resultReady)
            return
        }
        publish(phase: .capturing, requestID: request.id, captureStartedAt: now())
    }

    public func requestStop() {
        stopTask = Task { await self.stopCapture() }
    }

    public func stopCapture() async {
        guard state.phase == .capturing, let requestID = state.requestID else { return }
        guard let audio = engine.endCapture() else {
            finish(requestID: requestID, text: nil, error: "No audio was captured.")
            return
        }
        defer { try? FileManager.default.removeItem(at: audio.fileURL) }
        publish(phase: .transcribing, requestID: requestID)
        do {
            let text = try await transcriber.transcribe(audio)
            finish(requestID: requestID, text: text, error: nil)
        } catch {
            finish(requestID: requestID, text: nil, error: describe(error))
        }
    }

    public func cancelCapture() {
        guard state.phase == .capturing else { return }
        engine.cancelCapture()
        lastActivity = now()
        publish(phase: engine.isArmed ? .armed : .idle)
    }

    /// Called once a second by the app.
    public func tick() {
        let current = now()
        if policy.shouldForceStop(phase: state.phase, captureStartedAt: state.captureStartedAt, now: current) {
            requestStop()
        } else if policy.shouldDisarm(phase: state.phase, lastActivity: lastActivity, now: current) {
            disarm(message: "Mic turned off after \(Int(policy.idleTimeout / 60)) minutes idle.")
        } else if state.phase != .idle {
            state.heartbeat = current
            try? store.writeState(state)
        }
    }

    public func disarm(message: String? = nil) {
        let interruptedRequestID = state.phase == .capturing ? state.requestID : nil
        engine.cancelCapture()
        engine.disarm()
        if let interruptedRequestID {
            deposit(requestID: interruptedRequestID, text: nil, error: message ?? "The mic was turned off.")
        }
        publish(phase: .idle, message: message)
        if interruptedRequestID != nil {
            signals.post(.resultReady)
        }
    }

    private func finish(requestID: UUID, text: String?, error: String?) {
        deposit(requestID: requestID, text: text, error: error)
        lastActivity = now()
        publish(phase: engine.isArmed ? .armed : .idle, message: error)
        signals.post(.resultReady)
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
