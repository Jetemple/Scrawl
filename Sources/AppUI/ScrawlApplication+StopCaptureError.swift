import AppKit
import AudioCapture
import Foundation
import TranscriptionCore

/// Capture and transcription lifecycle handlers for StatusBarAppDelegate. Lives in this
/// extension file instead of ScrawlApplication.swift so that file stays below the
/// SwiftLint file_length ceiling (2100 code lines).
extension StatusBarAppDelegate {
    @MainActor
    func handleStopCaptureError(
        _ error: Error,
        activeOrigin: RecordingOrigin,
        operationGeneration: UInt64
    ) async {
        guard operationGeneration == activeOperationGeneration.current else {
            return
        }
        recordingOrigin = nil
        recordingStartedAt = nil
        updateRecordingActionRows()
        runtime.overlayController.setState(.idle)
        updateStatusIcon()
        setStatus("Stop error: \(describe(error))")
        if case AudioCaptureError.audioLevelTooLow = error {
            presentNoAudioCapturedMessage()
        } else if case AudioCaptureError.captureTooShort = error, activeOrigin != .manual {
            presentNoSpeechDetectedAlert()
        }
    }

    func handleTranscriptionProgress(_ event: TranscriptionProgressEvent, operationGeneration: UInt64) {
        let modelName = PreferencesModelState.displayName(forModelID: event.modelID)
        let message = switch event.phase {
        case .loadingModel:
            "Loading model: \(modelName)..."
        case .transcribing:
            "Transcribing with \(modelName)..."
        case .retryingOnCPU:
            "Retrying on CPU: \(modelName)..."
        }
        Task { @MainActor [weak self] in
            guard let self, operationGeneration == activeOperationGeneration.current else {
                return
            }
            applyStatus(message)
        }
    }

    @MainActor
    func handleTranscriptionFailure(
        _ error: Error,
        reason: String,
        operationGeneration: UInt64,
        isRecordingKept: Bool
    ) {
        guard operationGeneration == activeOperationGeneration.current else {
            if isRecordingKept {
                showRecordingKept("Earlier dictation failed")
            }
            return
        }
        runtime.overlayController.setState(.idle)
        updateStatusIcon()
        setStatus("\(reason): \(describe(error))")
        if isRecordingKept, case TranscriptionError.timedOut = error {
            // The same model would time out again.
            runtime.overlayController.showTransientMessage(
                "Transcription timed out. Pick a smaller model, then retry it from the Scrawl menu.",
                duration: 3
            )
            return
        }
        // Make sure every failure is visible without opening the menu. If no specific guidance was
        // shown, fall back to a transient overlay message in the pill the user is already watching.
        if presentTranscriptionGuidanceIfNeeded(for: error) {
            return
        }
        if isRecordingKept {
            showRecordingKept("Transcription failed")
        } else {
            runtime.overlayController.showTransientMessage("Transcription failed — \(describe(error))")
        }
    }

    /// The text was neither pasted nor saved, so the recording is all that is left of it.
    @MainActor
    func showUnpastedRecordingKept(after outcome: PasteOutcome, operationGeneration: UInt64) {
        guard operationGeneration == activeOperationGeneration.current, case let .failed(reason) = outcome else {
            showRecordingKept("Earlier dictation wasn't pasted")
            return
        }
        // The reason comes last because the overlay cuts off long messages.
        runtime.overlayController.showTransientMessage(
            "Couldn't paste. Retry it from the Scrawl menu. \(reason)",
            duration: 5
        )
    }

    private func showRecordingKept(_ problem: String) {
        runtime.overlayController.showTransientMessage("\(problem). Retry it from the Scrawl menu.", duration: 3)
    }
}
