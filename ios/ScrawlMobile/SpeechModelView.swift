import SwiftUI
import TranscriptionCore

extension AppModel {
    var selectedEngine: TranscriptionEngine {
        TranscriptionEngine.all.first(where: { $0.modelID == selectedEngineID }) ?? TranscriptionEngine.defaultEngine
    }

    /// The speech model row's value: the size once it's on the iPhone, otherwise where the
    /// download stands.
    var modelStatusText: String {
        switch modelState {
        case .ready: selectedEngine.downloadSize
        case .missing: "Not downloaded"
        case let .downloading(fraction): fraction.map { "\(Int($0 * 100))%" } ?? "Preparing…"
        case .failed: "Download failed"
        }
    }
}

/// The selected model's download, and the other engines to switch to.
struct SpeechModelView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            if model.modelState != .ready {
                Section {
                    download
                } footer: {
                    Text("One-time download (\(model.selectedEngine.downloadSize)); use Wi-Fi. After that, transcription never touches the network.")
                }
                .warmRows()
            }
            Section {
                ForEach(TranscriptionEngine.all) { engine in
                    engineRow(engine)
                }
            } header: {
                Text("Models")
            } footer: {
                Text("Each model downloads once. Sizes are exact on disk or approximate. Switching applies to the next dictation, never mid-recording.")
            }
            .warmRows()
        }
        .warmGroupedBackground()
        .navigationTitle("Speech Model")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var download: some View {
        switch model.modelState {
        case .ready:
            EmptyView()
        case .missing:
            Button("Download \(model.selectedEngine.displayName)") {
                Task { await model.downloadModel() }
            }
            .foregroundStyle(Palette.coralText)
        case let .downloading(fraction):
            if let fraction {
                ProgressView(value: fraction) {
                    Text("Downloading \(model.selectedEngine.displayName)")
                }
                .tint(Palette.coral)
            } else {
                ProgressView("Preparing…")
            }
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Palette.caution)
            Button("Try again") {
                Task { await model.downloadModel() }
            }
            .foregroundStyle(Palette.coralText)
        }
    }

    private func engineRow(_ engine: TranscriptionEngine) -> some View {
        Button {
            guard model.selectedEngineID != engine.modelID else { return }
            model.selectEngine(engine.modelID)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(engine.displayName)
                        .foregroundStyle(Palette.ink)
                    Text("\(engine.blurb) \(sizeText(engine)).")
                        .font(.footnote)
                        .foregroundStyle(Palette.ink2)
                }
                Spacer(minLength: 8)
                engineStatus(engine)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(Palette.coralText)
                .accessibilityLabel("Selected")
        } else {
            switch model.engineStates[engine.modelID] ?? .missing {
            case .ready:
                EmptyView()
            case .missing:
                Image(systemName: "arrow.down.circle")
                    .foregroundStyle(Palette.ink2)
                    .accessibilityLabel("Not downloaded")
            case .downloading:
                ProgressView()
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.caution)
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
