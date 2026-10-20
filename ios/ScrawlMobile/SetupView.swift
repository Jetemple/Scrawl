import AVFoundation
import DictationBridge
import SwiftUI
import TranscriptionCore
import UIKit

/// First-run setup: four steps that tick themselves off as they get done. Opens by itself once,
/// and again from Settings.
struct SetupView: View {
    static let dismissedKey = "setupDismissed"

    /// True for the automatic first launch, false when opened from Settings.
    let isFirstRun: Bool

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var micPermission = AVAudioApplication.shared.recordPermission
    @State private var keyboardAdded = false
    @State private var tryText = ""

    private var checklist: SetupChecklist {
        SetupChecklist(
            modelReady: model.modelState == .ready,
            microphoneAllowed: micPermission == .granted,
            keyboardAdded: keyboardAdded,
            hasDictated: model.lifetimeWords > 0
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(
                        checklist.isComplete
                            ? "In any app, hold the globe key and pick Scrawl."
                            : "Four steps, then you can dictate into any app."
                    )
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 8)
                    modelStep
                    microphoneStep
                    keyboardStep
                    tryStep
                    if checklist.isComplete {
                        Button(action: close) {
                            Text("Done")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .padding(.top, 8)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(checklist.isComplete ? "You're set" : "Set up Scrawl")
            .toolbar {
                if !checklist.isComplete {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(isFirstRun ? "Skip for now" : "Close", action: close)
                    }
                }
            }
        }
        .tint(coral)
        .onAppear(perform: refresh)
        // Coming back from Settings is the moment the keyboard and mic answers can change.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private var modelStep: some View {
        step(.model, "Download the speech model") {
            Text("One-time download (\(selectedEngine.downloadSize)); use Wi\u{2011}Fi. After that, transcription never touches the network.")
                .stepDetail()
            switch model.modelState {
            case .ready:
                EmptyView()
            case .missing:
                actionButton("Download", for: .model) {
                    Task { await model.downloadModel() }
                }
            case let .downloading(fraction):
                if let fraction {
                    ProgressView(value: fraction) {
                        Text("Downloading, \(Int(fraction * 100))%")
                            .font(.subheadline)
                    }
                } else {
                    ProgressView("Preparing…")
                }
            case let .failed(message):
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.red)
                actionButton("Try again", for: .model) {
                    Task { await model.downloadModel() }
                }
            }
        }
    }

    private var microphoneStep: some View {
        step(.microphone, "Allow the microphone") {
            if micPermission == .denied {
                Text("Microphone access is off for Scrawl. Turn it on in Settings.")
                    .stepDetail()
                actionButton("Open Settings", for: .microphone, action: openSettings)
            } else {
                Text("Scrawl records only while you dictate, and the audio stays on this iPhone.")
                    .stepDetail()
                actionButton("Allow microphone", for: .microphone) {
                    Task {
                        _ = await AVAudioApplication.requestRecordPermission()
                        refresh()
                    }
                }
            }
        }
    }

    private var keyboardStep: some View {
        step(.keyboard, "Add the Scrawl keyboard") {
            Text("Open Settings, tap Keyboards, and turn on Scrawl. Then turn on Allow Full Access.")
                .stepDetail()
            Text("Full Access lets the keyboard reach this app. Your audio and text stay on this iPhone.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            actionButton("Open Settings", for: .keyboard, action: openSettings)
        } doneNote: {
            // The system list shows the keyboard, but only a dictation proves Full Access.
            if !checklist.hasDictated {
                Text("Allow Full Access has to be on too.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var tryStep: some View {
        step(.tryIt, "Try a dictation") {
            if checklist.canTryDictation {
                tryControls
            } else {
                Text("Finish the model and microphone steps first.")
                    .stepDetail()
            }
        } doneNote: {
            if !tryText.isEmpty {
                tryField
            }
        }
    }

    @ViewBuilder
    private var tryControls: some View {
        Text("Turn on the mic and tap the box. Hold the globe key and pick Scrawl, then tap the mic, talk, and tap it again.")
            .stepDetail()
        if model.isArming {
            ProgressView("Loading model…")
        } else if model.phase == .idle || model.phase == .paused {
            actionButton("Turn on mic", for: .tryIt) {
                Task { await model.arm() }
            }
        } else {
            Label("Mic is on", systemImage: "mic.fill")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        if let error = model.errorMessage {
            Text(error)
                .font(.subheadline)
                .foregroundStyle(.red)
        }
        tryField
    }

    private var tryField: some View {
        TextField("Dictate here", text: $tryText, axis: .vertical)
            .lineLimit(2...5)
            .padding(10)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
    }

    private func step(
        _ step: SetupChecklist.Step,
        _ title: String,
        @ViewBuilder content: () -> some View,
        @ViewBuilder doneNote: () -> some View = { EmptyView() }
    ) -> some View {
        let isDone = checklist.isDone(step)
        return HStack(alignment: .top, spacing: 12) {
            StepBadge(number: step.rawValue + 1, isDone: isDone, isNext: checklist.nextStep == step)
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.headline)
                    .frame(minHeight: 28)
                if isDone {
                    doneNote()
                } else {
                    content()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    /// Only the next step's button is filled, so the eye lands on one thing to do.
    @ViewBuilder
    private func actionButton(_ title: String, for step: SetupChecklist.Step, action: @escaping () -> Void) -> some View {
        if checklist.nextStep == step {
            Button(title, action: action)
                .buttonStyle(.borderedProminent)
        } else {
            Button(title, action: action)
                .buttonStyle(.bordered)
        }
    }

    private var selectedEngine: TranscriptionEngine {
        TranscriptionEngine.all.first(where: { $0.modelID == model.selectedEngineID })
            ?? TranscriptionEngine.defaultEngine
    }

    private func refresh() {
        micPermission = AVAudioApplication.shared.recordPermission
        keyboardAdded = SetupChecklist.keyboardIsAdded(
            enabledKeyboards: UserDefaults.standard.stringArray(forKey: "AppleKeyboards")
        )
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }

    private func close() {
        UserDefaults.standard.set(true, forKey: Self.dismissedKey)
        dismiss()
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

private struct StepBadge: View {
    let number: Int
    let isDone: Bool
    let isNext: Bool

    var body: some View {
        ZStack {
            if isDone {
                Circle().fill(.tint)
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
            } else {
                Circle().strokeBorder(isNext ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary), lineWidth: 2)
                Text("\(number)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isNext ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
        }
        .frame(width: 28, height: 28)
        .accessibilityLabel(isDone ? "Done" : "Step \(number)")
    }
}

private extension Text {
    func stepDetail() -> some View {
        font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
