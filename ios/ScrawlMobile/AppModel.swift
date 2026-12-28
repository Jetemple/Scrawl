import AVFoundation
import DictationBridge
import SwiftUI
import TranscriptHistoryStore
import TranscriptionCore
import UIKit
import WritingStyle

@MainActor
final class AppModel: ObservableObject {
    enum ModelState: Equatable {
        case missing
        case downloading(Double?)
        case ready
        case failed(String)
    }

    static let idleChoices = [1, 3, 10, 30]
    private static let idleMinutesKey = "idleMinutes"
    private static let returnsToPreviousAppKey = "returnsToPreviousApp"
    private static let legacyWritingStyleKey = "writingStyle"

    /// The style for any app without its own. Lives in the App Group so the keyboard's style
    /// chip and the transcriber agree on it.
    @Published var writingStyle: WritingStyle {
        didSet {
            appStyles.defaultStyle = writingStyle
        }
    }

    @Published var idleMinutes: Int {
        didSet {
            UserDefaults.standard.set(idleMinutes, forKey: Self.idleMinutesKey)
            host.policy = ArmedSessionPolicy(idleTimeout: TimeInterval(idleMinutes * 60), maxCaptureDuration: host.policy.maxCaptureDuration)
            host.noteActivity()
        }
    }

    /// Live Activity master switch and element toggles. Stored in the App Group so the widget
    /// extension reads what Settings writes; a change clears the dedupe memory so the next
    /// push re-renders the activity.
    @Published var liveActivityEnabled = LiveActivitySettings.isEnabled {
        didSet {
            LiveActivitySettings.setEnabled(liveActivityEnabled)
            liveActivity.invalidateDedupe()
            syncLiveActivity()
        }
    }

    @Published var liveActivityCountdown = LiveActivitySettings.showsCountdown {
        didSet {
            LiveActivitySettings.setShowsCountdown(liveActivityCountdown)
            liveActivity.invalidateDedupe()
            syncLiveActivity()
        }
    }

    @Published var liveActivitySnippet = LiveActivitySettings.showsSnippet {
        didSet {
            LiveActivitySettings.setShowsSnippet(liveActivitySnippet)
            liveActivity.invalidateDedupe()
            syncLiveActivity()
        }
    }

    @Published var returnsToPreviousApp: Bool {
        didSet {
            UserDefaults.standard.set(returnsToPreviousApp, forKey: Self.returnsToPreviousAppKey)
        }
    }

    @Published private(set) var phase: DictationPhase = .idle
    @Published private(set) var hostMessage: String?
    @Published private(set) var selfTestStatus: String?
    @Published private(set) var modelState: ModelState
    @Published var selectedEngineID: String
    @Published private(set) var engineStates: [String: ModelState] = [:]
    @Published private(set) var history: [TranscriptRecord]
    @Published private(set) var lifetimeWords = 0
    @Published private(set) var unfinished: [PendingClip] = []
    @Published private(set) var retrying: Set<UUID> = []
    @Published var unfinishedNotice: String?
    private var recoveryTask: Task<Void, Never>?
    @Published var errorMessage: String?
    @Published var justArmedFromKeyboard = false
    @Published private(set) var isArming = false

    let engine: HotMicEngine
    let log: DiagnosticsLog
    let transcription: TranscriptionService

    var appStyles: AppStyleStore {
        transcription.styles
    }
    private let host: DictationHost
    private let liveActivity: LiveActivityController
    private let store: SharedStateStore
    private let mailbox: ResultMailbox
    private let signals: DarwinNotifier
    private var timer: Timer?
    private var memoryObserver: NSObjectProtocol?
    private var terminationObservers: [NSObjectProtocol] = []
    private var armAttemptGeneration = ArmAttemptGeneration()
    private var armTask: Task<Void, Never>?
    private var controlArmTask: Task<Void, Never>?
    private var warmTask: Task<Void, Never>?
    private var armingFromKeyboard = false
    private var returnPending = false
    private var returnTo: String?
    private var started = false

    init() {
        let log = DiagnosticsLog.shared
        let engine = HotMicEngine(log: log)
        let styles = AppStyleStore(defaults: UserDefaults(suiteName: BridgeConstants.appGroupID) ?? .standard)
        // Carry M2b's default over before seeding, since seeds are relative to the default.
        styles.adoptLegacyDefault(UserDefaults.standard.string(forKey: Self.legacyWritingStyleKey))
        styles.ensureSeeded()
        let transcription = TranscriptionService(styles: styles, log: log)
        let groupDirectory = BridgeConstants.appGroupDirectory()
        let directory = groupDirectory ?? URL.documentsDirectory.appendingPathComponent("bridge", isDirectory: true)
        let store = SharedStateStore(directory: directory)
        let mailbox = ResultMailbox(directory: directory)
        let signals = DarwinNotifier()
        self.log = log
        liveActivity = LiveActivityController(log: log)
        self.engine = engine
        self.transcription = transcription
        self.store = store
        self.mailbox = mailbox
        self.signals = signals
        modelState = transcription.isModelReady ? .ready : .missing
        selectedEngineID = transcription.selectedEngineID
        history = transcription.history.records()
        lifetimeWords = transcription.lifetime.total
        let savedIdleMinutes = UserDefaults.standard.object(forKey: Self.idleMinutesKey) as? Int ?? 3
        idleMinutes = savedIdleMinutes
        returnsToPreviousApp = UserDefaults.standard.object(forKey: Self.returnsToPreviousAppKey) as? Bool ?? true
        writingStyle = styles.defaultStyle
        let clipsDirectory = URL.applicationSupportDirectory
            .appendingPathComponent("Scrawl", isDirectory: true)
            .appendingPathComponent("pending", isDirectory: true)
        let clips = PendingClips(directory: clipsDirectory)
        host = DictationHost(
            engine: engine,
            transcriber: transcription,
            clips: clips,
            store: store,
            mailbox: mailbox,
            signals: signals,
            policy: ArmedSessionPolicy(idleTimeout: TimeInterval(savedIdleMinutes * 60))
        )
        if groupDirectory == nil {
            errorMessage = "The App Group is missing, so the keyboard can't reach the app. Check signing."
        }
        refreshEngineStates()
    }

    /// Idempotent. Called from `onAppear` and from `handle(url:)` (a cold launch from the keyboard).
    func start() {
        guard !started else { return }
        started = true
        UIDevice.current.isBatteryMonitoringEnabled = true
        if store.readState().phase != .idle {
            log.record("diedWhileArmed")
            try? store.writeState(.idle)
        }
        liveActivity.endLeftovers()
        host.onChange = { [weak self] state in
            self?.hostDidChange(state)
        }
        host.startListening()
        refreshLists()
        engine.onLostMicrophone = { [weak self] reason in
            MainActor.assumeIsolated { self?.host.disarm(message: reason) }
        }
        engine.onInterrupted = { [weak self] reason in
            MainActor.assumeIsolated { self?.host.engineWasInterrupted(message: reason) }
        }
        engine.onInterruptionEnded = { [weak self] in
            MainActor.assumeIsolated { self?.host.interruptionEnded() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.host.tick()
                self?.syncLiveActivity()
            }
        }
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.log.record("memoryWarning") }
        }
        // Clean-exit notifications do not fire when a suspended app is SIGKilled. When one does
        // fire, `terminate()` explicitly stops the engine and publishes an idle state.
        terminationObservers = [
            NotificationCenter.default.addObserver(
                forName: UIApplication.willTerminateNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.terminate() }
            },
            NotificationCenter.default.addObserver(
                forName: UIScene.didDisconnectNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.terminate() }
            },
        ]
        log.record("launched", Self.launchFields())
        // Preload the model in the background: a cold load takes ~20 s, and starting it
        // at launch means it is usually done before the mic is armed. Skipped when the
        // model was never downloaded.
        if transcription.isModelReady {
            Task {
                await ensureWarm()
            }
            recoverUnfinished()
        }
    }

    func handle(url: URL) {
        start()
        guard ArmLink.isArm(url) else { return }
        returnTo = ArmLink.returnBundleID(in: url)
        returnPending = true
        log.record("armRequested", [
            "source": "keyboard",
            "returnTo": returnTo ?? "none",
            "via": ArmLink.via(in: url) ?? "none",
            "breadcrumb": AppSwitcher.breadcrumbBundleID() ?? "none",
        ])
        armingFromKeyboard = true
        let attempt = armAttemptGeneration.current
        Task {
            await arm()
            guard armAttemptGeneration.isCurrent(attempt) else { return }
            armingFromKeyboard = false
            returnPending = false
            justArmedFromKeyboard = engine.isArmed && UIApplication.shared.applicationState == .active
        }
    }

    /// Bounces back to whatever app requested the mic. Called as soon as the app is visible and
    /// the mic is armed, so Jack does not have to tap the breadcrumb himself. A no-op once a
    /// return has already happened or been given up on for this arm.
    func returnToKeyboardApp() async {
        guard returnPending, engine.isArmed else { return }
        returnPending = false
        let fallbackBundleID = returnTo
        returnTo = nil
        guard returnsToPreviousApp else { return }
        if let route = await AppSwitcher.returnToPreviousApp(fallbackBundleID: fallbackBundleID) {
            log.record("returned", ["route": route.rawValue])
            // iOS can accept the switch and still keep Scrawl in front, so check it really left.
            try? await Task.sleep(for: .milliseconds(1500))
            if UIApplication.shared.applicationState == .active {
                log.record("returnIgnored", ["route": route.rawValue])
            }
        } else {
            log.record("returnFailed", ["returnTo": fallbackBundleID ?? "none"])
        }
    }

    /// Which build on which iPhone, so a shared log can be read without asking.
    private static func launchFields() -> [String: Any] {
        var system = utsname()
        uname(&system)
        let hardware = withUnsafeBytes(of: system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let info = Bundle.main.infoDictionary
        return [
            "os": UIDevice.current.systemVersion,
            "device": hardware,
            "version": info?["CFBundleShortVersionString"] as? String ?? "?",
            "build": info?["CFBundleVersion"] as? String ?? "?",
        ]
    }

    func arm() async {
        let attempt = armAttemptGeneration.current
        // A second tap while loading joins the in-flight arming instead of doubling it.
        if let armTask {
            // The system breadcrumb may need a moment after the app opens before it is valid.
            try? await Task.sleep(for: .milliseconds(300))
            guard armAttemptGeneration.isCurrent(attempt) else { return }
            await returnToKeyboardApp()
            await armTask.value
            return
        }
        errorMessage = nil
        guard !engine.isArmed else {
            host.noteActivity()
            // The system breadcrumb may need a moment after the app opens before it is valid.
            try? await Task.sleep(for: .milliseconds(300))
            guard armAttemptGeneration.isCurrent(attempt) else { return }
            await returnToKeyboardApp()
            return
        }
        guard transcription.isModelReady else {
            errorMessage = "Download the speech model first."
            log.record("armFailed", ["error": "modelNotDownloaded"])
            return
        }
        let hasPermission = await AVAudioApplication.requestRecordPermission()
        guard armAttemptGeneration.isCurrent(attempt) else { return }
        guard hasPermission else {
            errorMessage = HotMicError.permissionDenied.errorDescription
            log.record("armFailed", ["error": "permissionDenied"])
            return
        }
        isArming = true
        defer {
            if armAttemptGeneration.isCurrent(attempt) {
                isArming = false
            }
        }
        let task = Task {
            guard armAttemptGeneration.isCurrent(attempt), !Task.isCancelled else { return }
            do {
                try engine.arm()
            } catch {
                errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                log.record("armFailed", ["error": String(describing: error)])
                return
            }
            host.engineIsLoading()
            // The system breadcrumb may need a moment after the app opens before it is valid.
            try? await Task.sleep(for: .milliseconds(300))
            guard armAttemptGeneration.isCurrent(attempt), !Task.isCancelled else { return }
            await returnToKeyboardApp()
            // A cold model load takes ~20 s. The host stays loading until the model answers.
            // Dictation can start in the meantime; the host holds the clip and transcribes it
            // once `engineDidArm()` says the model is ready.
            let startedAt = Date()
            await ensureWarm()
            // A mic paused mid-load still needs to hear that the model is ready.
            guard armAttemptGeneration.isCurrent(attempt), engine.isArmed || host.isPaused else { return }
            log.record("modelWarm", ["ms": Int(Date().timeIntervalSince(startedAt) * 1000)])
            host.engineDidArm()
        }
        armTask = task
        await task.value
        if armAttemptGeneration.isCurrent(attempt) {
            armTask = nil
        }
    }

    /// The Action Button and Control Center path, run by `ArmMicIntent` with Scrawl in the
    /// background. Returns as soon as the mic is on, even while the model loads, so the intent
    /// finishes well inside its time budget; the Live Activity shows the rest.
    func armFromControl() async throws {
        start()
        log.record("armRequested", ["source": "control"])
        errorMessage = nil
        guard !engine.isArmed else {
            host.noteActivity()
            return
        }
        let attempt = armAttemptGeneration.current
        if controlArmTask == nil {
            controlArmTask = Task { [weak self] in
                guard let self, self.armAttemptGeneration.isCurrent(attempt) else { return }
                await self.arm()
                if self.armAttemptGeneration.isCurrent(attempt) {
                    self.controlArmTask = nil
                }
            }
        }
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(250))
            guard armAttemptGeneration.isCurrent(attempt) else {
                throw MicIntentError.failed("Scrawl closed before the mic turned on. Try again.")
            }
            if engine.isArmed { return }
            if let errorMessage { throw MicIntentError.failed(errorMessage) }
        }
        log.record("armFailed", ["error": "controlTimeout"])
        throw MicIntentError.failed("The mic didn't turn on. Open Scrawl and try again.")
    }

    func disarm() {
        host.disarm()
    }

    /// Warms the model, joining an in-flight warm instead of doubling it.
    private func ensureWarm() async {
        if let warmTask {
            await warmTask.value
            return
        }
        let task = Task {
            await transcription.warmUp()
        }
        warmTask = task
        await task.value
        warmTask = nil
    }

    private func terminate() {
        log.record("terminated")
        invalidateArmAttempts()
        liveActivity.endBeforeExit()
        // A scene can disconnect while the process remains alive; never rely on deinit to stop audio.
        host.disarm()
    }

    func noteActivity() {
        host.noteActivity()
    }

    func refreshEngineStates() {
        var states: [String: ModelState] = [:]
        for engine in TranscriptionEngine.all {
            states[engine.modelID] = transcription.isEngineReady(engine.modelID) ? .ready : .missing
        }
        engineStates = states
    }

    func selectEngine(_ modelID: String) {
        guard phase == .idle else {
            errorMessage = "Turn off the mic before switching engines."
            return
        }
        guard transcription.isEngineReady(modelID) else {
            Task { await downloadEngine(modelID) }
            return
        }
        transcription.selectedEngineID = modelID
        selectedEngineID = modelID
        modelState = .ready
        refreshEngineStates()
    }

    func downloadModel() async {
        await downloadEngine(selectedEngineID)
    }

    func downloadEngine(_ modelID: String) async {
        if case .downloading = engineStates[modelID] {
            return
        }
        setEngineState(.downloading(nil), for: modelID)
        log.record("modelDownloadStarted", ["engine": modelID])
        do {
            try await transcription.prepareEngine(modelID) { fraction in
                Task { @MainActor [weak self] in
                    guard let self, case .downloading = engineStates[modelID] else { return }
                    setEngineState(.downloading(fraction), for: modelID)
                }
            }
            if transcription.isEngineReady(modelID) {
                setEngineState(.ready, for: modelID)
                log.record("modelReady", ["engine": modelID])
                selectEngine(modelID)
            } else {
                setEngineState(.failed("The download finished but the model files are incomplete."), for: modelID)
                log.record("modelDownloadFailed", ["error": "cacheIncomplete", "engine": modelID])
            }
        } catch {
            setEngineState(
                .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription),
                for: modelID
            )
            log.record("modelDownloadFailed", ["error": String(describing: error), "engine": modelID])
        }
    }

    /// The selected engine's state is also what the main screen and setup show, so a download
    /// has to report there as it goes, not only when it ends.
    private func setEngineState(_ state: ModelState, for modelID: String) {
        engineStates[modelID] = state
        if modelID == selectedEngineID {
            modelState = state
        }
    }

    func deleteEngine(_ modelID: String) async {
        guard modelID != selectedEngineID else {
            errorMessage = "Switch to another engine before deleting this one."
            return
        }
        do {
            try await transcription.deleteEngine(modelID)
            log.record("modelDeleted", ["engine": modelID])
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        refreshEngineStates()
    }

    func sceneDidChange(to scenePhase: ScenePhase) {
        log.record("scene", ["phase": String(describing: scenePhase)])
        switch scenePhase {
        case .active:
            host.noteActivity()
            refreshLists()
        case .background:
            justArmedFromKeyboard = false
        default:
            break
        }
    }

    /// Drives the same signals and files the keyboard uses, from inside the app.
    func runBridgeSelfTest() async {
        guard engine.isArmed else {
            selfTestStatus = "Turn on the mic first."
            return
        }
        let request = BridgeRequest(issuedAt: Date())
        do {
            try store.writeRequest(request)
        } catch {
            selfTestStatus = "Failed: couldn't write the request (\(error.localizedDescription))."
            return
        }
        selfTestStatus = "Recording for 3 seconds. Say anything."
        signals.post(.startCapture)
        try? await Task.sleep(for: .seconds(3))
        signals.post(.stopCapture)
        selfTestStatus = "Waiting for the result…"
        for _ in 0..<60 {
            if let result = mailbox.consume(requestID: request.id) {
                if let text = result.text {
                    selfTestStatus = "Passed: \(text)"
                } else {
                    selfTestStatus = "Failed: \(result.errorMessage ?? "no text and no error")"
                }
                log.record("selfTest", ["passed": result.text != nil])
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        selfTestStatus = "Failed: no result after 30 seconds."
        log.record("selfTest", ["passed": false])
    }

    private func refreshLists() {
        history = transcription.history.records()
        lifetimeWords = transcription.lifetime.total
        unfinished = host.unfinishedClips()
        log.record("refreshLists", ["unfinished": unfinished.count, "history": history.count])
    }

    /// Retries every unfinished clip once the mic is armed and idle. Guarded so a second arm
    /// (or the initial `start()` call racing an arm) never runs two recovery passes at once.
    func recoverUnfinished() {
        guard recoveryTask == nil else { return }
        recoveryTask = Task {
            defer { recoveryTask = nil }
            guard transcription.isModelReady else { return }
            await ensureWarm()
            let outcomes = await host.recoverUnfinished()
            log.record("recovered", ["count": outcomes.count])
            refreshLists()
        }
    }

    func retry(_ clip: PendingClip) {
        guard !retrying.contains(clip.id) else { return }
        retrying.insert(clip.id)
        Task {
            await host.retry(clip)
            retrying.remove(clip.id)
            refreshLists()
        }
    }

    func discard(_ clip: PendingClip) {
        host.discardClip(clip)
        refreshLists()
    }

    func deleteHistory(ids: Set<UUID>) throws {
        defer { history = transcription.history.records() }
        try transcription.history.delete(ids: ids)
    }

    func clearHistory() throws {
        defer { history = transcription.history.records() }
        try transcription.history.clear()
    }

    private func hostDidChange(_ state: BridgeState) {
        phase = state.phase
        hostMessage = state.message
        if state.phase == .idle {
            justArmedFromKeyboard = false
            invalidateArmAttempts()
        }
        if state.phase == .paused {
            justArmedFromKeyboard = false
        }
        if state.phase == .loading, armingFromKeyboard, UIApplication.shared.applicationState == .active {
            justArmedFromKeyboard = true
        }
        if state.phase == .armed || state.phase == .idle || state.phase == .paused {
            refreshLists()
        }
        if state.phase == .armed {
            recoverUnfinished()
        }
        log.record("phase", [
            "phase": state.phase.rawValue,
            "appState": appStateName(),
            "battery": Double(UIDevice.current.batteryLevel),
        ])
        syncLiveActivity()
    }

    private func invalidateArmAttempts() {
        armAttemptGeneration.invalidate()
        armingFromKeyboard = false
        returnPending = false
        returnTo = nil
        justArmedFromKeyboard = false
        isArming = false
        armTask?.cancel()
        armTask = nil
        controlArmTask?.cancel()
        controlArmTask = nil
    }

    /// Called on every host change and every 1 s tick. The controller dedupes, so this only
    /// pushes when something visible moved (a new phase, a postponed idle deadline, new text).
    private func syncLiveActivity() {
        liveActivity.sync(
            ActivitySnapshot(
                state: host.state,
                idleDeadline: host.idleDeadline,
                lastText: history.first?.text
            ),
            isEnabled: liveActivityEnabled
        )
    }

    private func appStateName() -> String {
        switch UIApplication.shared.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
    }
}
