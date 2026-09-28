import Foundation

/// The keyboard's half of the bridge: what the mic button does, the start/stop/cancel signals,
/// consume-once insertion, and starting a recording by itself when Jack comes back from arming
/// the app. UI-free so `swift test` covers it.
@MainActor
public final class KeyboardClient {
    public enum MicAction: Equatable, Sendable {
        case none
        case openApp
    }

    /// How long the app gets to pick up a start request before the keyboard gives up on it.
    public static let startTimeout: TimeInterval = 2
    /// How long after "Open Scrawl" a return to the keyboard still starts recording by itself.
    public static let armIntentWindow: TimeInterval = 60
    /// Holds shorter than this are treated as a tap: recording continues until the next tap.
    /// Holds at or past this are treated as hold-to-talk: releasing stops the recording.
    public static let holdThreshold: TimeInterval = 0.4
    private static let armIntentKey = "armIntentAt"
    private static let modelOptimizationMessage =
        "Optimizing speech model. First launch after an update can take about 20 seconds."

    public private(set) var mode: KeyboardMode = .needsArm
    public private(set) var pendingRequestID: UUID?
    public var hasFullAccess: () -> Bool = { false }
    public var textBeforeCursor: () -> String? = { nil }
    /// The app this keyboard is typing into, stamped on each request so the app can use that
    /// app's writing style. `KeyboardModel` supplies it from `HostApp.lookUp`.
    public var hostBundleID: () -> String? = { nil }
    public var onInsert: ((String) -> Void)?
    public var onChange: (() -> Void)?

    private let store: SharedStateStore?
    private let mailbox: ResultMailbox?
    private let signals: BridgeSignaling
    private let defaults: UserDefaults
    private let now: () -> Date
    private var state: BridgeState = .idle
    private var pendingIssuedAt: Date?
    private struct Press {
        var at: Date
        var startedRecording: Bool
    }
    private var press: Press?
    private var notice: String?
    public private(set) var lastRequestFailed = false
    private var isVisible = false

    /// `directory` is the App Group container, nil when the keyboard can't reach it.
    public init(
        directory: URL?,
        signals: BridgeSignaling,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = { Date() }
    ) {
        store = directory.map { SharedStateStore(directory: $0) }
        mailbox = directory.map { ResultMailbox(directory: $0) }
        self.signals = signals
        self.defaults = defaults
        self.now = now
    }

    /// The status line: the latest notice, else the app's reason for turning the mic off.
    public var statusText: String? {
        if let notice { return notice }
        return switch mode {
        case .needsArm: state.message
        case .loading: Self.modelOptimizationMessage
        default: nil
        }
    }

    /// Darwin notifications arrive on the main thread.
    public func startListening() {
        signals.observe(.stateChanged) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
        signals.observe(.resultReady) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    public func becameVisible() {
        isVisible = true
        refresh()
    }

    /// The keyboard is going away. Cancel a recording it started, and drop a pending result so
    /// the text can't land in a different field later. A finished transcript still reaches the
    /// app's Recent list.
    public func becameHidden() {
        isVisible = false
        press = nil
        guard pendingRequestID != nil else { return }
        if mode != .transcribing {
            signals.post(.cancelCapture)
        }
        clearPending()
    }

    public func refresh() {
        reload()
        onChange?()
    }

    public func tapMic() -> MicAction {
        reload()
        notice = nil
        defer { onChange?() }
        switch mode {
        case .needsFullAccess:
            notice = store != nil && !hasFullAccess()
                ? "Turn on Allow Full Access in Settings > General > Keyboard > Keyboards > Scrawl."
                : "The keyboard can't reach the Scrawl app. Reinstall it from Xcode."
            return .none
        case .needsArm:
            clearPending()
            defaults.set(now().timeIntervalSinceReferenceDate, forKey: Self.armIntentKey)
            return .openApp
        case .loading:
            defaults.set(now().timeIntervalSinceReferenceDate, forKey: Self.armIntentKey)
            notice = "Recording starts when the model is ready."
            return .none
        case .ready:
            // A second tap before the app answers still means stop: Darwin notifications arrive
            // in order, so the app starts and then stops.
            if pendingRequestID == nil {
                beginCapture()
            } else {
                signals.post(.stopCapture)
            }
            return .none
        case .capturing:
            signals.post(.stopCapture)
            return .none
        case .transcribing:
            return .none
        }
    }

    /// Touch-down on the mic key. Starts recording immediately if the mic is ready and idle;
    /// otherwise behaves like the first half of a tap (opens the app, or queues while loading).
    public func pressMic() {
        lastRequestFailed = false
        reload()
        defer { onChange?() }
        switch mode {
        case .ready where pendingRequestID == nil:
            notice = nil
            beginCapture()
            press = Press(at: now(), startedRecording: true)
        default:
            press = Press(at: now(), startedRecording: false)
        }
    }

    /// Touch-up on the mic key. A press that started recording and was held past
    /// `holdThreshold` stops it; a quick tap leaves recording running for a second tap to stop.
    /// A press that did not start recording (mic was off or loading) falls through to `tapMic()`
    /// so the app still opens or the tap still queues.
    @discardableResult
    public func releaseMic() -> MicAction {
        guard let ended = endPress() else { return .none }
        return ended.startedRecording ? .none : tapMic()
    }

    /// Touch-cancel (finger dragged off the key, or the system interrupted the touch). Same
    /// stop-if-held behavior as `releaseMic()`, but never falls through to `tapMic()`: an
    /// abandoned press when the mic was off should not surprise-open the app.
    public func abandonPress() {
        _ = endPress()
    }

    private func endPress() -> Press? {
        guard let ended = press else { return nil }
        press = nil
        if ended.startedRecording, now().timeIntervalSince(ended.at) >= Self.holdThreshold, pendingRequestID != nil {
            signals.post(.stopCapture)
        }
        onChange?()
        return ended
    }

    /// The ✕ button: throw away the recording in progress.
    public func cancel() {
        guard pendingRequestID != nil else { return }
        signals.post(.cancelCapture)
        clearPending()
        onChange?()
    }

    public func appDidNotOpen() {
        defaults.removeObject(forKey: Self.armIntentKey)
        notice = "Open the Scrawl app and turn on the mic."
        onChange?()
    }

    private func reload() {
        let current = now()
        state = store?.readState() ?? .idle
        collectResult(now: current)
        if pendingRequestID != nil, state.requestID != pendingRequestID,
           let issuedAt = pendingIssuedAt, current.timeIntervalSince(issuedAt) > Self.startTimeout {
            clearPending()
            notice = "Scrawl didn't respond. Try again."
            lastRequestFailed = true
        }
        mode = KeyboardMode.resolve(hasFullAccess: store != nil && hasFullAccess(), state: state, now: current)
        startIfJustArmed(now: current)
    }

    private func collectResult(now current: Date) {
        guard let requestID = pendingRequestID,
              let result = mailbox?.consume(requestID: requestID, now: current) else { return }
        clearPending()
        if let text = result.text, !text.isEmpty {
            notice = nil
            onInsert?(InsertionSpacing.text(text, insertedAfter: textBeforeCursor()))
        } else {
            notice = result.errorMessage ?? "Nothing was transcribed."
        }
    }

    private func startIfJustArmed(now current: Date) {
        guard defaults.object(forKey: Self.armIntentKey) != nil else { return }
        let intentAt = Date(timeIntervalSinceReferenceDate: defaults.double(forKey: Self.armIntentKey))
        if current.timeIntervalSince(intentAt) > Self.armIntentWindow {
            defaults.removeObject(forKey: Self.armIntentKey)
            return
        }
        guard isVisible, mode == .ready, pendingRequestID == nil else { return }
        defaults.removeObject(forKey: Self.armIntentKey)
        notice = nil
        beginCapture()
    }

    private func beginCapture() {
        guard let store else { return }
        let request = BridgeRequest(issuedAt: now(), hostBundleID: hostBundleID())
        do {
            try store.writeRequest(request)
        } catch {
            notice = "Couldn't reach Scrawl: \(error.localizedDescription)"
            return
        }
        pendingRequestID = request.id
        pendingIssuedAt = request.issuedAt
        signals.post(.startCapture)
    }

    private func clearPending() {
        pendingRequestID = nil
        pendingIssuedAt = nil
    }
}
