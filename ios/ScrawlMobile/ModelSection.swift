import SwiftUI
import TranscriptionCore

/// Download affordance for the selected engine. The main screen only shows this while
/// the selected engine is missing, so after the first download it disappears.
struct ModelSection: View {
    @EnvironmentObject private var model: AppModel

    private var selectedEngine: TranscriptionEngine {
        TranscriptionEngine.all.first(where: { $0.modelID == model.selectedEngineID })
            ?? TranscriptionEngine.defaultEngine
    }

    var body: some View {
        Section {
            switch model.modelState {
            case .ready:
                LabeledContent(selectedEngine.displayName, value: "Ready")
            case .missing:
                LabeledContent(selectedEngine.displayName, value: "Not downloaded")
                Button("Download") {
                    Task { await model.downloadModel() }
                }
            case let .downloading(fraction):
                if let fraction {
                    ProgressView(value: fraction) {
                        Text("Downloading")
                    }
                } else {
                    ProgressView("Preparing…")
                }
            case let .failed(message):
                Text(message)
                    .foregroundStyle(.red)
                Button("Try again") {
                    Task { await model.downloadModel() }
                }
            }
        } header: {
            Text("Speech model")
        } footer: {
            Text("One-time download (\(selectedEngine.downloadSize)); use Wi-Fi. After that, transcription never touches the network.")
        }
    }
}
