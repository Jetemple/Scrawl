import AVFoundation
import DictationBridge
import Foundation

enum HotMicError: LocalizedError {
    case permissionDenied
    case noInput
    case notArmed
    case busy

    var errorDescription: String? {
        switch self {
        case .permissionDenied: "Microphone access is off. Turn it on in Settings > Scrawl."
        case .noInput: "No microphone is available right now."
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
    }

    var onLostMicrophone: ((String) -> Void)?
    private(set) var isArmed = false

    private let engine = AVAudioEngine()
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
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.mixWithOthers, .allowBluetoothHFP, .defaultToSpeaker]
        )
        try session.setActive(true)
        try startEngine()
        installObservers()
        isArmed = true
        log.record("armed", ["route": routeDescription()])
    }

    func beginCapture() throws {
        guard isArmed else { throw HotMicError.notArmed }
        guard !hasSink() else { throw HotMicError.busy }
        let format = engine.inputNode.outputFormat(forBus: 0)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("capture-\(UUID().uuidString).caf")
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
        log.record("captureEnded", ["seconds": seconds, "droppedBuffers": finished.droppedBuffers])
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
        guard isArmed else { return }
        isArmed = false
        cancelCapture()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        removeObservers()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        log.record("disarmed")
    }

    // MARK: - Engine

    private func startEngine() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw HotMicError.noInput }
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
        let center = NotificationCenter.default
        observers = [
            center.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: session,
                queue: .main
            ) { [weak self] note in
                guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: raw) == .began
                else { return }
                self?.lose("The mic was interrupted by a call or another app.")
            },
            center.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: engine,
                queue: .main
            ) { [weak self] _ in
                self?.handleConfigurationChange()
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

    /// A route change (AirPods connecting, say) stops the engine. Between dictations, restart
    /// it on the new route. Mid-dictation the file's format may no longer match, so give up.
    private func handleConfigurationChange() {
        guard isArmed else { return }
        guard !hasSink() else {
            lose("The audio route changed while recording.")
            return
        }
        engine.inputNode.removeTap(onBus: 0)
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
        guard isArmed else { return }
        log.record("lostMicrophone", ["reason": reason])
        onLostMicrophone?(reason)
        disarm()
    }

    private func routeDescription() -> String {
        session.currentRoute.inputs.map(\.portType.rawValue).joined(separator: ",")
    }
}
