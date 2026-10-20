import DictationBridge
import SwiftUI
import TranscriptionCore

/// Engine switching and test tools. Nothing here is needed for everyday dictation.
struct DeveloperView: View {
    @EnvironmentObject private var model: AppModel
    private let appGroupReady = BridgeConstants.appGroupDirectory() != nil

    var body: some View {
        Form {
            Section {
                ForEach(TranscriptionEngine.all) { engine in
                    engineRow(engine)
                }
            } header: {
                Text("Speech model")
            } footer: {
                Text("Each engine downloads once; sizes shown are exact on disk or approximate. Switching applies to the next dictation, never mid-recording.")
            }
            SelfTestSection()
            Section {
                LabeledContent("App Group", value: appGroupReady ? "OK" : "Missing")
                NavigationLink("Bake-off") {
                    BenchView()
                }
            } header: {
                Text("Diagnostics")
            } footer: {
                Text("The bake-off compares Parakeet with WhisperKit and Apple's own recognizer on your voice.")
            }
        }
        .navigationTitle("Developer")
    }

    private func engineRow(_ engine: TranscriptionEngine) -> some View {
        HStack {
            Button(action: { model.selectEngine(engine.modelID) }) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(engine.displayName)
                        Text("\(engine.blurb) \(sizeText(engine)).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    engineStatus(engine)
                }
            }
            .buttonStyle(.plain)
            .disabled(model.selectedEngineID == engine.modelID)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if model.selectedEngineID != engine.modelID, model.transcription.canDelete(engine.modelID) {
                Button("Delete", role: .destructive) {
                    Task { await model.deleteEngine(engine.modelID) }
                }
            }
        }
    }

    @ViewBuilder
    private func engineStatus(_ engine: TranscriptionEngine) -> some View {
        if model.selectedEngineID == engine.modelID {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else {
            switch model.engineStates[engine.modelID] ?? .missing {
            case .ready:
                Image(systemName: "circle")
                    .foregroundStyle(.secondary)
            case .missing:
                Image(systemName: "arrow.down.circle")
                    .foregroundStyle(.secondary)
            case .downloading:
                ProgressView()
            case .failed:
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(.red)
                    .accessibilityLabel("Download failed. Tap to retry.")
            }
        }
    }

    private func sizeText(_ engine: TranscriptionEngine) -> String {
        // An engine that was never downloaded can report an empty cache; show the download size then.
        if let bytes = model.transcription.diskSize(for: engine.modelID), bytes > 0 {
            return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
        return engine.downloadSize
    }
}
