import AVFoundation
import DictationBridge
import SwiftUI
import UIKit

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var phase: DictationPhase = .idle
    @Published private(set) var hostMessage: String?
    @Published private(set) var selfTestStatus: String?
    @Published var errorMessage: String?
    @Published var justArmedFromKeyboard = false

    let engine: HotMicEngine
    let log: DiagnosticsLog
    private let host: DictationHost
    private let store: SharedStateStore
    private let mailbox: ResultMailbox
    private let signals: DarwinNotifier
    private var timer: Timer?
    private var memoryObserver: NSObjectProtocol?
    private var started = false

    init() {
        let log = DiagnosticsLog.shared
        let engine = HotMicEngine(log: log)
        let groupDirectory = BridgeConstants.appGroupDirectory()
        let directory = groupDirectory ?? URL.documentsDirectory.appendingPathComponent("bridge", isDirectory: true)
        let store = SharedStateStore(directory: directory)
        let mailbox = ResultMailbox(directory: directory)
        let signals = DarwinNotifier()
        self.log = log
        self.engine = engine
        self.store = store
        self.mailbox = mailbox
        self.signals = signals
        host = DictationHost(
            engine: engine,
            transcriber: CaptureOnlyTranscriber(),
            store: store,
            mailbox: mailbox,
            signals: signals
        )
        if groupDirectory == nil {
            errorMessage = "The App Group is missing, so the keyboard can't reach the app. Check signing."
        }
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
        host.onChange = { [weak self] state in
            self?.hostDidChange(state)
        }
        host.startListening()
        engine.onLostMicrophone = { [weak self] reason in
            MainActor.assumeIsolated { self?.host.disarm(message: reason) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.host.tick() }
        }
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.log.record("memoryWarning") }
        }
        log.record("launched")
    }

    func handle(url: URL) {
        start()
        guard url.scheme == BridgeConstants.urlScheme, url.host == BridgeConstants.armHost else { return }
        log.record("armRequested", ["source": "keyboard"])
        Task {
            await arm()
            justArmedFromKeyboard = engine.isArmed
        }
    }

    func arm() async {
        errorMessage = nil
        guard !engine.isArmed else {
            host.noteActivity()
            return
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            errorMessage = HotMicError.permissionDenied.errorDescription
            log.record("armFailed", ["error": "permissionDenied"])
            return
        }
        do {
            try engine.arm()
            host.engineDidArm()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            log.record("armFailed", ["error": String(describing: error)])
        }
    }

    func disarm() {
        host.disarm()
    }

    func noteActivity() {
        host.noteActivity()
    }

    func sceneDidChange(to scenePhase: ScenePhase) {
        log.record("scene", ["phase": String(describing: scenePhase)])
        switch scenePhase {
        case .active:
            host.noteActivity()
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

    private func hostDidChange(_ state: BridgeState) {
        phase = state.phase
        hostMessage = state.message
        if state.phase == .idle {
            justArmedFromKeyboard = false
        }
        log.record("phase", [
            "phase": state.phase.rawValue,
            "appState": appStateName(),
            "battery": Double(UIDevice.current.batteryLevel),
        ])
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
