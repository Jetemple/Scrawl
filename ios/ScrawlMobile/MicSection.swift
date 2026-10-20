import DictationBridge
import SwiftUI

struct MicSection: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Section {
            if model.justArmedFromKeyboard {
                Label(
                    model.phase == .loading
                        ? "Mic is on. Tap ◀ in the top-left corner to go back. You can dictate while the model loads."
                        : "Mic is on. Tap ◀ in the top-left corner to go back.",
                    systemImage: "arrow.uturn.backward"
                )
                .font(.headline)
                .foregroundStyle(.tint)
            }
            LabeledContent {
                Text(statusText)
            } label: {
                Label("Status", systemImage: "mic.fill")
            }
            if let message = model.hostMessage {
                Text(message)
                    .foregroundStyle(.secondary)
            }
            if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }
            if model.isArming {
                ProgressView("Loading model…")
            } else {
                // A paused mic comes back by itself; both buttons let Jack decide sooner.
                if model.phase == .idle || model.phase == .paused {
                    Button(action: {
                        Task { await model.arm() }
                    }) {
                        Text("Turn on mic")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(coral)
                }
                if model.phase != .idle {
                    Button("Turn off mic", role: .destructive) {
                        model.disarm()
                    }
                }
            }
        } header: {
            Text("Mic")
        } footer: {
            Text(footerText)
        }
    }

    private var footerText: String {
        let idle = model.idleMinutes == 1 ? "1 minute" : "\(model.idleMinutes) minutes"
        return "While the mic is on, iOS shows an orange dot. Your words are kept until they become text, "
            + "you delete them, or 7 days pass. The mic turns itself off after \(idle) without dictation."
    }

    private var statusText: String {
        switch model.phase {
        case .idle: "Off"
        case .loading: "On, loading model"
        case .armed: "On, ready"
        case .paused: "Paused"
        case .capturing: "Listening"
        case .transcribing: "Transcribing"
        }
    }

    /// The macOS brand coral, matching the keyboard mic ring.
    private var coral: Color {
        Color(
            red: ScrawlBrand.coral.red,
            green: ScrawlBrand.coral.green,
            blue: ScrawlBrand.coral.blue
        )
    }
}
