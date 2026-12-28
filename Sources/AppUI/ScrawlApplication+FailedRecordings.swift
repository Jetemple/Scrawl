import AppKit
import os
import TranscriptionCore

/// A finished recording on its way to becoming pasted text.
struct RecordingToPaste {
    let audioURL: URL
    let durationMS: Int?
    let target: NSRunningApplication?
    let operationGeneration: UInt64
    /// Starts the status line when the transcription fails, e.g. "Hold release".
    let reason: String
    /// Chosen from the menu after an earlier failure, not dictated just now.
    let isRetry: Bool
}

/// Turning a recording into text, and keeping its audio when that fails.
extension StatusBarAppDelegate {
    private static let log = Logger(subsystem: "com.jetemple.scrawl", category: "FailedRecordings")

    /// Deletes the audio only once its text has been pasted or can be found again.
    func transcribeAndPaste(_ recording: RecordingToPaste) async {
        let settings = runtime.settingsStore.load()
        let vocabulary = runtime.dictionaryStore.terms()
        let generation = recording.operationGeneration
        let appBundleID = recording.target?.bundleIdentifier
        let request = TranscriptionRequest(
            audioFileURL: recording.audioURL,
            modelID: settings.modelID,
            language: settings.language,
            promptContext: PreferencesContentState.vocabularyPrompt(terms: vocabulary),
            vocabulary: vocabulary.map(\.value),
            progressHandler: { [weak self] event in
                self?.handleTranscriptionProgress(event, operationGeneration: generation)
            }
        )
        do {
            let result = try await runtime.whisperProvider.transcribe(request)
            let corrected = runtime.dictionaryStore.apply(to: result.text)
            let text = settings.formatted(corrected, appBundleID: appBundleID)
            let outcome = await pasteToTargetApp(
                text,
                target: recording.target,
                operationGeneration: generation,
                isDictation: !recording.isRetry
            )
            let isSaved = await handleTranscriptionSuccess(
                latencyMS: result.latencyMS,
                recordingDurationMS: recording.durationMS,
                transcript: text,
                appBundleID: appBundleID,
                operationGeneration: generation
            )
            if outcome.reachedTheUser || isSaved {
                try? FileManager.default.removeItem(at: recording.audioURL)
            } else if keep(recording) {
                await showUnpastedRecordingKept(after: outcome, operationGeneration: generation)
            }
        } catch {
            let isKept = keepAfterFailure(recording, error: error)
            await handleTranscriptionFailure(
                error,
                reason: recording.reason,
                operationGeneration: generation,
                isRecordingKept: isKept
            )
        }
    }

    private func keepAfterFailure(_ recording: RecordingToPaste, error: Error) -> Bool {
        if let error = error as? TranscriptionError, error.meansNoSpeech, !recording.isRetry {
            try? FileManager.default.removeItem(at: recording.audioURL)
            return false
        }
        return keep(recording)
    }

    private func keep(_ recording: RecordingToPaste) -> Bool {
        do {
            try runtime.failedRecordingStore.keep(recording.audioURL)
            Self.log.notice("Kept a recording that was not turned into text")
            return true
        } catch {
            Self.log.error("Could not keep a recording: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

// MARK: - Menu

extension StatusBarAppDelegate {
    private static let recordedAtFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    /// Hidden while nothing is kept.
    func refreshFailedRecordingsMenu() {
        guard let failedRecordingsItem else { return }
        let recordings = runtime.failedRecordingStore.recordings()
        let submenu = NSMenu()
        for recording in recordings {
            let item = NSMenuItem(
                title: Self.retryTitle(for: recording),
                action: #selector(retryFailedRecording(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = recording.url
            submenu.addItem(item)
        }
        submenu.addItem(.separator())
        let deleteItem = NSMenuItem(
            title: "Delete All…",
            action: #selector(deleteFailedRecordings(_:)),
            keyEquivalent: ""
        )
        deleteItem.target = self
        submenu.addItem(deleteItem)
        failedRecordingsItem.submenu = submenu
        failedRecordingsItem.isHidden = recordings.isEmpty
    }

    private static func retryTitle(for recording: FailedRecordingStore.Recording) -> String {
        let recordedAt = recordedAtFormatter.string(from: recording.recordedAt)
        guard let duration = recording.duration else { return "Retry: \(recordedAt)" }
        let length = Duration.seconds(duration.rounded(.up)).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))
        return "Retry: \(recordedAt) (\(length))"
    }

    @MainActor
    @objc func retryFailedRecording(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        guard !hasActiveOperation else {
            runtime.overlayController.showTransientMessage("Wait for the current dictation to finish before retrying")
            return
        }
        guard validateTranscriptionPrerequisites(origin: .manual) else { return }

        activeOperationGeneration.beginActiveOperation()
        runtime.overlayController.setState(.transcribing)
        updateStatusIcon()
        setStatus("Transcribing...")

        let duration = runtime.failedRecordingStore.recordings().first { $0.url == url }?.duration
        let recording = RecordingToPaste(
            audioURL: url,
            durationMS: duration.map { Int($0 * 1000) },
            target: lastExternalActiveApp,
            operationGeneration: activeOperationGeneration.current,
            reason: "Retry",
            isRetry: true
        )
        Task { await transcribeAndPaste(recording) }
    }

    @MainActor
    @objc private func deleteFailedRecordings(_: NSMenuItem) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Delete Failed Recordings?"
        alert.informativeText = "This permanently deletes every recording Scrawl could not turn into text."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        NSApplication.shared.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try runtime.failedRecordingStore.deleteAll()
            setStatus("Deleted failed recordings")
        } catch {
            setStatus("Could not delete recordings: \(describe(error))")
        }
    }
}
