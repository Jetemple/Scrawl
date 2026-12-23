import AppKit
import os

/// The waits between a hotkey stop and the paste. Lives in this extension file so
/// ScrawlApplication.swift stays below the SwiftLint file_length ceiling.
extension StatusBarAppDelegate {
    private static let timingLog = Logger(subsystem: "com.jetemple.scrawl", category: "Timing")

    /// Reads the microphone level for as long as the recording runs. Separate from the recording
    /// pill's own polling, which is off when Reduce Motion is on.
    func startTrailingSpeechDetection() {
        trailingSpeech = TrailingSpeechDetector()
        micLevelTimer?.invalidate()
        let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            self?.readMicLevel()
        }
        timer.tolerance = 0.008
        RunLoop.main.add(timer, forMode: .common)
        micLevelTimer = timer
    }

    func stopTrailingSpeechDetection() {
        micLevelTimer?.invalidate()
        micLevelTimer = nil
    }

    private func readMicLevel() {
        guard let level = runtime.audioCaptureService.currentAveragePower() else { return }
        let now = ProcessInfo.processInfo.systemUptime
        trailingSpeech.add(decibels: level, at: now)
        if let finalize = pendingGraceFinalize, trailingSpeech.hasGoneQuiet(at: now) {
            finalize.perform()
            // The same item is still scheduled for the end of the grace window.
            finalize.cancel()
        }
    }

    /// Makes sure `target` has focus before ⌘V is sent.
    @MainActor
    func focusForPaste(_ target: NSRunningApplication?, isDictation: Bool) async {
        let decision = PasteFocusDecision.decide(
            target: target?.processIdentifier,
            frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            isDictation: isDictation
        )
        guard decision == .activateAndWait else { return }
        if let target, !target.isTerminated {
            _ = target.activate(options: [.activateAllWindows])
        }
        try? await Task.sleep(nanoseconds: 180_000_000)
    }

    /// Logs how long the user waited, without any of the transcript.
    func logStopTiming() {
        guard let stopRequestedAt, let micClosedAt else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let total = Int((now - stopRequestedAt) * 1000)
        let micOpen = Int((micClosedAt - stopRequestedAt) * 1000)
        Self.timingLog.notice("Stop to paste: total=\(total)ms micOpen=\(micOpen)ms")
    }
}
