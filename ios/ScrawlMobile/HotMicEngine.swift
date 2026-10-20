import AVFoundation
import DictationBridge
import Foundation

enum HotMicError: LocalizedError {
    case permissionDenied
    case noInput
    case notArmed
    case busy
    case routeChanging

    var errorDescription: String? {
        switch self {
        case .permissionDenied: "Microphone access is off. Turn it on in Settings > Scrawl."
        case .noInput: "No microphone is available right now."
        case .routeChanging: "The audio route is still changing. Try again in a moment."
        case .notArmed: "The mic is off."
        case .busy: "The mic is already recording."
        }
    }
}

/// The hot mic. `arm()` runs in the foreground and starts an input tap that keeps running in
/// the background under `UIBackgroundModes: audio`. Buffers are dropped until `beginCapture()`
/// opens a file, so a dictation can start later without bringing the app forward.
final class HotMicEngine: CaptureEngine, @unchecked Sendable {
    private struct DetachedSink {
        var file: AVAudioFile
        var url: URL
        var sampleRate: Double
        var frames: AVAudioFramePosition = 0
        var droppedBuffers = 0
        /// Loudest sample so far, so the log can tell a silent mic from a quiet speaker.
        var peak: Float = 0
    }

    var onLostMicrophone: ((String) -> Void)?
    /// iOS took the mic for a call, Siri, or another app. The listener is expected to `pause()`.
    var onInterrupted: ((String) -> Void)?
    /// The interruption is over. The listener decides whether to `resume()`.
    var onInterruptionEnded: (() -> Void)?
    private(set) var isArmed = false
    /// Interrupted: the engine is stopped, the observers stay so the mic can come back.
    private var isPaused = false

    /// Replaced on every start; see `startEngine()`.
    private var engine = AVAudioEngine()
    private let session = AVAudioSession.sharedInstance()
    private let log: DiagnosticsLog
    private let lock = NSLock()
    private var sink: DetachedSink?
    private var observers: [NSObjectProtocol] = []

    init(log: DiagnosticsLog = .shared) {
        self.log = log
    }

    func arm() throws {
        guard !isArmed else { return }
        try activate()
        installObservers()
        isPaused = false
        isArmed = true
        log.record("armed", ["route": routeDescription()])
    }

    func pause() {
        guard isArmed else { return }
        isArmed = false
        isPaused = true
        cancelCapture()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        log.record("paused")
    }

    /// Runs in the background when an interruption ends there. iOS may refuse to start a
    /// recording from the background; the error is logged and thrown so the host turns the mic off.
    func resume() throws {
        guard isPaused else { return }
        do {
            try activate()
        } catch {
            log.record("resumeFailed", ["error": String(describing: error)])
            throw error
        }
        isPaused = false
        isArmed = true
        log.record("resumed", ["route": routeDescription()])
    }

    /// Records to exactly the file the host gives it (a `PendingClips` audio URL).
    func beginCapture(to url: URL) throws {
        guard isArmed else { throw HotMicError.notArmed }
        guard !hasSink() else { throw HotMicError.busy }
        let format = engine.inputNode.outputFormat(forBus: 0)
        let file = try AVAudioFile(
            forWriting: url,
            settings: format.settings,
            commonFormat: format.commonFormat,
            interleaved: format.isInterleaved
        )
        lock.lock()
        sink = DetachedSink(file: file, url: url, sampleRate: format.sampleRate)
        lock.unlock()
        log.record("captureStarted", ["sampleRate": format.sampleRate])
    }

    func endCapture() -> CapturedAudio? {
        guard let finished = detachSink() else { return nil }
        finished.file.close()
        let seconds = Double(finished.frames) / finished.sampleRate
        log.record("captureEnded", [
            "seconds": seconds,
            "droppedBuffers": finished.droppedBuffers,
            "peak": (Double(finished.peak) * 1000).rounded() / 1000,
        ])
        guard finished.frames > 0 else {
            try? FileManager.default.removeItem(at: finished.url)
            return nil
        }
        return CapturedAudio(fileURL: finished.url, duration: seconds)
    }

    func cancelCapture() {
        guard let cancelled = detachSink() else { return }
        cancelled.file.close()
        try? FileManager.default.removeItem(at: cancelled.url)
        log.record("captureCancelled")
    }

    func disarm() {
        guard isArmed || isPaused else { return }
        isArmed = false
        isPaused = false
        cancelCapture()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        removeObservers()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        log.record("disarmed")
    }

    // MARK: - Engine

    private func activate() throws {
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.mixWithOthers, .allowBluetoothHFP, .defaultToSpeaker]
        )
        try session.setActive(true)
        try startEngine()
    }

    /// Starts on a fresh engine. A long-lived engine keeps the input format of the route it last
    /// ran on, and once the hardware rate has moved (CarPlay is 24 kHz, the built-in mic 48 kHz)
    /// `installTap` raises an Objective-C exception that Swift cannot catch, aborting the app.
    private func startEngine() throws {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw HotMicError.noInput }
        // The same check `installTap` makes, as a thrown error instead of a crash.
        let hardwareRate = input.inputFormat(forBus: 0).sampleRate
        guard format.sampleRate == hardwareRate else {
            log.record("formatMismatch", ["tapRate": format.sampleRate, "hardwareRate": hardwareRate])
            throw HotMicError.routeChanging
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            self?.handle(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    /// Runs on the tap's thread. Writes only while a capture is open.
    private func handle(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard var current = sink else { return }
        do {
            try current.file.write(from: buffer)
            current.frames += AVAudioFramePosition(buffer.frameLength)
            if let channel = buffer.floatChannelData?[0] {
                for index in 0..<Int(buffer.frameLength) {
                    current.peak = max(current.peak, abs(channel[index]))
                }
            }
        } catch {
            current.droppedBuffers += 1
        }
        sink = current
    }

    private func hasSink() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return sink != nil
    }

    private func detachSink() -> DetachedSink? {
        lock.lock()
        defer { lock.unlock() }
        let detached = sink
        sink = nil
        return detached
    }

    // MARK: - Interruptions

    private func installObservers() {
        // A paused mic still has its observers; arming it again must not double them.
        removeObservers()
        let center = NotificationCenter.default
        observers = [
            center.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: session,
                queue: .main
            ) { [weak self] note in
                self?.handleInterruption(note)
            },
            // Not bound to `engine`: it is replaced on every start, and a retired one may still post.
            center.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self, note.object as AnyObject? === engine else { return }
                handleConfigurationChange()
            },
            center.addObserver(
                forName: AVAudioSession.mediaServicesWereResetNotification,
                object: session,
                queue: .main
            ) { [weak self] _ in
                self?.lose("iOS reset its audio services.")
            },
        ]
    }

    private func removeObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
    }

    /// An interruption pauses the mic instead of turning it off, so it can come back by itself
    /// when the call or other app is done. iOS does not always send the end.
    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            guard isArmed else { return }
            log.record("interrupted", ["reason": note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt ?? 0])
            onInterrupted?("A call or another app took the mic.")
            // The engine is stopped either way; make sure this side knows it.
            pause()
        case .ended:
            guard isPaused else { return }
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            log.record("interruptionEnded", [
                "shouldResume": AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume),
            ])
            onInterruptionEnded?()
        @unknown default:
            break
        }
    }

    /// A route change (AirPods connecting, say) stops the engine. Between dictations, restart
    /// it on the new route. Mid-dictation the file's format may no longer match, so give up.
    private func handleConfigurationChange() {
        guard isArmed else { return }
        guard !hasSink() else {
            lose("The audio route changed while recording.")
            return
        }
        do {
            try startEngine()
            log.record("engineRestarted", ["route": routeDescription()])
        } catch {
            lose("The mic stopped after an audio route change.")
        }
    }

    /// Tells the app first (it deposits an error for any open request), then tears down.
    /// `isArmed` stays true until `disarm()` so the teardown is not skipped.
    private func lose(_ reason: String) {
        guard isArmed || isPaused else { return }
        log.record("lostMicrophone", ["reason": reason])
        onLostMicrophone?(reason)
        disarm()
    }

    private func routeDescription() -> String {
        session.currentRoute.inputs.map(\.portType.rawValue).joined(separator: ",")
    }
}
