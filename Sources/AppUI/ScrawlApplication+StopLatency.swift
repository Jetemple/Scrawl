import AppKit
import os
import TranscriptionCore

/// The waits between a hotkey stop and the paste. Lives in this extension file so
/// ScrawlApplication.swift stays below the SwiftLint file_length ceiling.
extension StatusBarAppDelegate {
    private static let timingLog = Logger(subsystem: "com.jetemple.scrawl", category: "Timing")

    /// Reads the microphone level for as long as the recording runs. Separate from the recording
    /// pill's own polling, which is off when Reduce Motion is on.
    func startTrailingSpeechDetection() {
        trailingSpeech = TrailingSpeechDetector()
        micLevelTimer?.invalidate()
        let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in
            self?.readMicLevel()
        }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        micLevelTimer = timer
    }

    func stopTrailingSpeechDetection() {
        micLevelTimer?.invalidate()
        micLevelTimer = nil
    }

    /// Starts the wait for a last word after a hotkey stop.
    func beginGraceWindow(stopRequestedAt: TimeInterval) {
        readMicLevel()
        trailingSpeech.stopRequested(at: stopRequestedAt)
        if let heardUntil = trailingSpeech.heardUntil {
            let delay = Int((stopRequestedAt - heardUntil) * 1000)
            Self.timingLog.notice("Microphone audio arrives \(delay)ms late")
        }
        transcribeBeforeMicrophoneCloses()
    }

    private func readMicLevel() {
        for reading in runtime.audioCaptureService.takeLevelReadings() {
            trailingSpeech.add(decibels: reading.decibels, at: reading.endTime)
        }
        // Judged up to the audio heard so far, so audio that arrives late only keeps the microphone open longer.
        if let heardUntil = trailingSpeech.heardUntil, trailingSpeech.hasGoneQuiet(at: heardUntil) {
            endGraceWindow()
        }
    }

    /// Closes the microphone now if it is only open for a last word.
    private func endGraceWindow() {
        guard let finalize = pendingGraceFinalize else { return }
        finalize.perform()
        // The same item is still scheduled for the end of the grace window.
        finalize.cancel()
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

    /// Logs how long the user waited and what kept the microphone open, without any of the transcript.
    func logStopTiming() {
        guard let stopRequestedAt, let micClosedAt else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let total = Int((now - stopRequestedAt) * 1000)
        let micOpen = Int((micClosedAt - stopRequestedAt) * 1000)
        Self.timingLog.notice("Stop to paste: total=\(total)ms micOpen=\(micOpen)ms")
        if let sound = trailingSpeech.soundAfterStop {
            let last = sound.lastSound.map { "\(Int($0 * 1000))ms" } ?? "none"
            Self.timingLog.notice(
                "After the stop: lastSound=\(last, privacy: .public) loudest=\(sound.loudestDecibels)dB quietBelow=\(sound.quietDecibels)dB"
            )
        }
    }
}

// MARK: - Transcribing while recording

extension StatusBarAppDelegate {
    /// Lets the provider work through a long dictation as it is spoken, so the paste does not wait for all of it.
    func transcribeWhileRecording(modelID: String) {
        guard
            let provider = runtime.whisperProvider as? any RecordingFollowingProvider,
            let url = runtime.audioCaptureService.captureFileURL
        else {
            return
        }
        let vocabulary = runtime.dictionaryStore.terms().map(\.value)
        Task { await provider.followRecording(at: url, modelID: modelID, vocabulary: vocabulary) }
    }

    /// Starts on the transcript while the microphone is still open for a last word.
    private func transcribeBeforeMicrophoneCloses() {
        guard
            let provider = runtime.whisperProvider as? any RecordingFollowingProvider,
            let url = runtime.audioCaptureService.captureFileURL
        else {
            return
        }
        Task { @MainActor in
            await provider.recordingIsEnding(at: url)
            // A new recording may have started by now, and it is not the one that ended.
            guard await provider.speechHasEnded(at: url), runtime.audioCaptureService.captureFileURL == url else { return }
            endGraceWindow()
        }
    }
}
