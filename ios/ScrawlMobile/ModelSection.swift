import SwiftUI

struct ModelSection: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Section {
            switch model.modelState {
            case .ready:
                LabeledContent("Parakeet v3", value: "Ready")
            case .missing:
                LabeledContent("Parakeet v3", value: "Not downloaded")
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
            Text("One-time download from Hugging Face; use Wi-Fi. After that, transcription never touches the network.")
        }
    }
}
