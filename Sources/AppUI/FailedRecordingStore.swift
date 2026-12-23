import AVFoundation
import Foundation
import TranscriptionCore

/// Recordings that never became text. Each stays on disk until a retry works or the user deletes it.
struct FailedRecordingStore {
    struct Recording: Equatable {
        let url: URL
        let recordedAt: Date
        /// nil when the file cannot be read as audio.
        let duration: TimeInterval?
    }

    /// Outside the temporary folder, which is swept at launch.
    let directory: URL

    /// Moves a recording into the store. A recording that is already there stays where it is.
    func keep(_ audioURL: URL) throws {
        let keptURL = directory.appending(path: audioURL.lastPathComponent)
        guard audioURL.standardizedFileURL.path != keptURL.standardizedFileURL.path else { return }
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try FileManager.default.moveItem(at: audioURL, to: keptURL)
    }

    /// Newest first.
    func recordings() -> [Recording] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names
            .filter { $0.hasSuffix(".wav") }
            .map { recording(at: directory.appending(path: $0)) }
            .sorted { $0.recordedAt > $1.recordedAt }
    }

    func deleteAll() throws {
        for recording in recordings() {
            try FileManager.default.removeItem(at: recording.url)
        }
    }

    private func recording(at url: URL) -> Recording {
        let modifiedAt = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let audio = try? AVAudioFile(forReading: url)
        return Recording(
            url: url,
            recordedAt: modifiedAt ?? .distantPast,
            duration: audio.map { Double($0.length) / $0.fileFormat.sampleRate }
        )
    }
}

extension TranscriptionError {
    /// The model ran and heard no words, so the recording holds nothing worth keeping.
    var meansNoSpeech: Bool {
        switch self {
        case .noSpeechDetected:
            return true
        case let .executionFailed(message):
            let normalized = message.uppercased()
            return ["BLANK_AUDIO", "EMPTY TRANSCRIPT", "NO SPEECH"].contains { normalized.contains($0) }
        case .providerUnavailable, .modelMissing, .timedOut:
            return false
        }
    }
}
