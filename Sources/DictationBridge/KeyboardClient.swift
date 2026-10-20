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
    /// How long after a recording starts by itself a hidden keyboard still counts as the trip to
    /// the app. Later than this, Jack left.
    public static let autoStartRetryWindow: TimeInterval = 3
    private static let armIntentKey = "armIntentAt"
    private static let modelLoadingMessage =
        "The speech model is still loading. Start talking and your words appear when it's ready."

    public private(set) var mode: KeyboardMode = .needsArm
    public private(set) var pendingRequestID: UUID?
    public var hasFullAccess: () -> Bool = { false }
    public var textBeforeCursor: () -> String? = { nil }
    public var textAfterCursor: () -> String? = { nil }
    /// The app this keyboard is typing into, stamped on each request so the app can use that
    /// app's writing style. `KeyboardModel` supplies it from `HostApp.lookUp`.
    public var hostBundleID: () -> String? = { nil }
    public var onInsert: ((String) -> Void)?
    /// Deletes this many characters before the cursor.
    public var onDelete: ((Int) -> Void)?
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
    /// The latest hint or problem from a tap or a result, until the next tap clears it.
    public private(set) var notice: String?
    /// What the last dictation put in the field, spacing included, until it's undone or the
    /// keyboard goes away.
    private var lastInsertion: String?
    /// The text after the cursor when the last dictation went in. Typing at the cursor leaves it
    /// alone; moving the cursor or the field changes it.
    private var textAfterLastInsertion = ""
    /// When the mic tap that led to the pending recording asked for the app, if that recording
    /// started by itself and Jack hasn't touched the mic since.
    private var autoStartIntentAt: TimeInterval?
    public private(set) var lastRequestFailed = false
    private var isVisible = false
    /// The app hears a cancel a moment after it's posted. Until then the state still reads
    /// `capturing`, and this keeps the keyboard from taking that recording back over.
    private var cancelledRequestID: UUID?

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
        case .loading: Self.modelLoadingMessage
        default: nil
        }
    }

    /// The app's reason for turning the mic off, while the keyboard shows it off.
    public var micOffReason: String? {
        mode == .needsArm ? state.message : nil
    }

    /// True when the app paused the mic (a call or another app took the audio) rather than
    /// turning it off.
    public var micIsPaused: Bool {
        mode == .needsArm && state.phase == .paused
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

    /// The keyboard is going away. A recording keeps going, unless Jack was holding the mic key,
    /// and a keyboard that comes back while it does takes it over. Let go of the request so a result can't land in a field nobody is
    /// looking at; a transcript that finishes meanwhile still reaches the app's Recent list.
    public func becameHidden() {
        isVisible = false
        let wasHolding = press?.startedRecording == true
        press = nil
        lastInsertion = nil
        guard pendingRequestID != nil else { return }
        if mode != .transcribing, wasHolding {
            // Nobody can let go of a key that's gone, so the hold would turn into hands-free
            // recording.
            cancelledRequestID = pendingRequestID
            signals.post(.cancelCapture)
        } else if mode != .transcribing, let autoStartIntentAt, let issuedAt = pendingIssuedAt,
                  now().timeIntervalSince(issuedAt) <= Self.autoStartRetryWindow {
            // The app can answer before iOS reports the trip to it, so the recording started too
            // early. Cancel it, put the intent back, and start again when the keyboard returns.
            cancelledRequestID = pendingRequestID
            signals.post(.cancelCapture)
            defaults.set(autoStartIntentAt, forKey: Self.armIntentKey)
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
        autoStartIntentAt = nil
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
        case .ready, .loading:
            // Recording doesn't need the speech model, so it starts while the model loads too.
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

    /// Touch-down on the mic key. Starts recording immediately if the mic is on and idle;
    /// otherwise behaves like the first half of a tap (opens the app).
    public func pressMic() {
        lastRequestFailed = false
        reload()
        autoStartIntentAt = nil
        defer { onChange?() }
        switch mode {
        case .ready where pendingRequestID == nil, .loading where pendingRequestID == nil:
            notice = nil
            beginCapture()
            press = Press(at: now(), startedRecording: true)
        default:
            press = Press(at: now(), startedRecording: false)
        }
    }

    /// Touch-up on the mic key. A press that started recording and was held past
    /// `holdThreshold` stops it; a quick tap leaves recording running for a second tap to stop.
    /// A press that did not start recording (mic was off) falls through to `tapMic()` so the
    /// app still opens.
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
        cancelledRequestID = pendingRequestID
        signals.post(.cancelCapture)
        clearPending()
        onChange?()
    }

    /// True while the last dictation is still the text right before the cursor, and the cursor
    /// hasn't moved to some other copy of it.
    public var canUndoInsertion: Bool {
        undoCount != nil
    }

    /// The undo key: take the last dictation back out of the field.
    public func undoInsertion() {
        guard let count = undoCount else { return }
        lastInsertion = nil
        onDelete?(count)
        onChange?()
    }

    private var undoCount: Int? {
        guard let lastInsertion, (textAfterCursor() ?? "") == textAfterLastInsertion else { return nil }
        return InsertionUndo.count(for: lastInsertion, before: textBeforeCursor())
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
        adoptRunningCapture(now: current)
        mode = KeyboardMode.resolve(hasFullAccess: store != nil && hasFullAccess(), state: state, now: current)
        startIfJustArmed(now: current)
    }

    private func collectResult(now current: Date) {
        guard let requestID = pendingRequestID,
              let result = mailbox?.consume(requestID: requestID, now: current) else { return }
        clearPending()
        if let text = result.text, !text.isEmpty {
            notice = nil
            let inserted = InsertionSpacing.text(text, insertedAfter: textBeforeCursor())
            lastInsertion = inserted
            textAfterLastInsertion = textAfterCursor() ?? ""
            onInsert?(inserted)
        } else {
            notice = result.errorMessage ?? "Nothing was transcribed."
        }
    }

    /// A recording that outlived its keyboard belongs to the one on screen now, so stopping it
    /// here types the words here. Only while it's still recording: one that already ended was
    /// stopped somewhere else and goes to Recent.
    private func adoptRunningCapture(now current: Date) {
        guard isVisible, pendingRequestID == nil, state.phase == .capturing, state.isAppResponsive(now: current),
              let requestID = state.requestID, requestID != cancelledRequestID else { return }
        pendingRequestID = requestID
        pendingIssuedAt = current
    }

    private func startIfJustArmed(now current: Date) {
        guard defaults.object(forKey: Self.armIntentKey) != nil else { return }
        let intentAt = Date(timeIntervalSinceReferenceDate: defaults.double(forKey: Self.armIntentKey))
        if current.timeIntervalSince(intentAt) > Self.armIntentWindow {
            defaults.removeObject(forKey: Self.armIntentKey)
            return
        }
        guard isVisible, mode == .ready || mode == .loading, pendingRequestID == nil else { return }
        defaults.removeObject(forKey: Self.armIntentKey)
        notice = nil
        beginCapture()
        if pendingRequestID != nil {
            autoStartIntentAt = intentAt.timeIntervalSinceReferenceDate
        }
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
        autoStartIntentAt = nil
    }
}
