import AVFoundation
import DictationBridge
import SwiftUI
import TranscriptionCore
import UIKit

/// First-run setup: one page per step, then a page to try it. Opens by itself once, and again
/// from the main screen.
struct SetupView: View {
    static let dismissedKey = "setupDismissed"

    enum Entry: Identifiable {
        /// The automatic first launch, on the first step that isn't done.
        case firstRun
        /// The readiness card's Set up, on the first step that isn't done.
        case nextStep
        /// The Setup guide row, from step 1.
        case fromStart

        var id: Self {
            self
        }
    }

    let entry: Entry

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var micPermission = AVAudioApplication.shared.recordPermission
    @State private var keyboardAdded = false
    @State private var tryText = ""
    @State private var page: SetupChecklist.Step?

    /// The three numbered steps. Trying a dictation is the page after them, not a fourth step.
    private static let numberedSteps: [SetupChecklist.Step] = [.model, .microphone, .keyboard]

    private var checklist: SetupChecklist {
        SetupChecklist(
            modelReady: model.modelState == .ready,
            microphoneAllowed: micPermission == .granted,
            keyboardAdded: keyboardAdded,
            hasDictated: model.lifetimeWords > 0
        )
    }

    private var current: SetupChecklist.Step {
        page ?? checklist.nextStep ?? .tryIt
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pageContent
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            footer
        }
        .background(Palette.background.ignoresSafeArea())
        .tint(Palette.coralText)
        .onAppear {
            refresh()
            page = entry == .fromStart ? .model : checklist.nextStep ?? .tryIt
        }
        // Coming back from Settings is the moment the keyboard and mic answers can change.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    // MARK: Chrome

    private var header: some View {
        HStack(spacing: 16) {
            Button {
                go(to: SetupChecklist.Step(rawValue: current.rawValue - 1))
            } label: {
                Image(systemName: "arrow.left")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 28, height: 44, alignment: .leading)
            }
            .foregroundStyle(Palette.coralText)
            .opacity(current == .model ? 0 : 1)
            .disabled(current == .model)
            .accessibilityLabel("Back")

            HStack(spacing: 6) {
                ForEach(Self.numberedSteps, id: \.self) { step in
                    Capsule()
                        .fill(step.rawValue <= current.rawValue ? Palette.ink : Palette.fill3)
                        .frame(height: 4)
                }
            }
            .accessibilityHidden(true)

            Button(entry == .firstRun ? "Skip" : "Close", action: close)
                .font(.body)
                .foregroundStyle(Palette.ink2)
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    @ViewBuilder
    private var pageContent: some View {
        switch current {
        case .model: modelPage
        case .microphone: microphonePage
        case .keyboard: keyboardPage
        case .tryIt: tryPage
        }
    }

    private func intro(_ step: SetupChecklist.Step?, title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let step, let index = Self.numberedSteps.firstIndex(of: step) {
                Text("Step \(index + 1) of \(Self.numberedSteps.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.ink2)
            }
            Text(title)
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(body)
                .font(.title3)
                .foregroundStyle(Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 24)
    }

    // MARK: Primary action

    private struct PrimaryAction {
        var title: String
        var caption: String?
        var isBusy = false
        var perform: () -> Void
    }

    private var footer: some View {
        let action = primaryAction
        return VStack(spacing: 10) {
            Button(action: action.perform) {
                ZStack {
                    Text(action.title).opacity(action.isBusy ? 0 : 1)
                    if action.isBusy {
                        ProgressView().tint(Palette.onCoral)
                    }
                }
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Palette.onCoral)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Palette.coral, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(PressFade())
            .disabled(action.isBusy)
            if let caption = action.caption {
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(Palette.ink2)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private var primaryAction: PrimaryAction {
        switch current {
        case .model:
            switch model.modelState {
            case .ready:
                return PrimaryAction(title: "Continue") { go(to: .microphone) }
            case .missing:
                return PrimaryAction(title: "Download", caption: "\(model.selectedEngine.downloadSize). Use Wi‑Fi.") {
                    Task { await model.downloadModel() }
                }
            case .downloading:
                return PrimaryAction(
                    title: "Continue",
                    caption: "You can allow the microphone while this downloads."
                ) { go(to: .microphone) }
            case let .failed(message):
                return PrimaryAction(title: "Try Again", caption: message) {
                    Task { await model.downloadModel() }
                }
            }
        case .microphone:
            switch micPermission {
            case .granted:
                return PrimaryAction(title: "Continue") { go(to: .keyboard) }
            case .denied:
                return PrimaryAction(
                    title: "Open Settings",
                    caption: "Microphone access is off for Scrawl. Turn it on in Settings."
                ) { openSettings() }
            default:
                return PrimaryAction(title: "Allow Microphone", caption: "iOS asks next. You can change this in Settings.") {
                    Task {
                        let granted = await AVAudioApplication.requestRecordPermission()
                        refresh()
                        if granted { go(to: .keyboard) }
                    }
                }
            }
        case .keyboard:
            if checklist.isDone(.keyboard) {
                return PrimaryAction(title: "Continue", caption: checklist.hasDictated ? nil : "Make sure Allow Full Access is on too.") {
                    go(to: .tryIt)
                }
            }
            return PrimaryAction(title: "Open Settings") { openSettings() }
        case .tryIt:
            if !checklist.canTryDictation {
                return PrimaryAction(title: "Finish Setup", caption: "The model and the microphone come first.") {
                    go(to: checklist.nextStep)
                }
            }
            if model.isArming {
                return PrimaryAction(title: "Turn On Mic", isBusy: true) {}
            }
            if model.phase == .idle || model.phase == .paused {
                return PrimaryAction(title: "Turn On Mic") {
                    Task { await model.arm() }
                }
            }
            return PrimaryAction(title: "Done", perform: close)
        }
    }

    // MARK: Helpers

    private var idleText: String {
        model.idleMinutes == 1 ? "1 idle minute" : "\(model.idleMinutes) idle minutes"
    }

    private func go(to step: SetupChecklist.Step?) {
        guard let step else { return }
        withAnimation(.easeInOut(duration: 0.2)) { page = step }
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
}

private extension SetupView {
    // MARK: Pages

    var modelPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            intro(
                .model,
                title: "Download the speech model",
                body: "Scrawl turns speech into text on this iPhone. The model downloads once, then works offline."
            )
            SetupSection(header: "Speech model", footer: "You can switch models later in Scrawl.") {
                SetupRow(isLast: true) {
                    Text(model.selectedEngine.displayName)
                } value: {
                    modelStatus
                }
            }
        }
    }

    @ViewBuilder
    var modelStatus: some View {
        switch model.modelState {
        case .ready:
            StatusValue(text: "Downloaded", icon: "checkmark", color: Palette.ready)
        case .missing:
            Text(model.selectedEngine.downloadSize).foregroundStyle(Palette.ink2)
        case let .downloading(fraction):
            HStack(spacing: 8) {
                if let fraction {
                    ProgressView(value: fraction).frame(width: 64).tint(Palette.coral)
                    Text("\(Int(fraction * 100))%").monospacedDigit().foregroundStyle(Palette.ink2)
                } else {
                    ProgressView()
                }
            }
        case .failed:
            StatusValue(text: "Failed", icon: "exclamationmark.triangle", color: Palette.caution)
        }
    }

    var microphonePage: some View {
        VStack(alignment: .leading, spacing: 0) {
            intro(
                .microphone,
                title: "Allow the microphone",
                body: "iOS doesn't let keyboards record. The Scrawl app listens for the keyboard, and only while you dictate."
            )
            SetupSection(
                header: "How dictation starts",
                footer: "The mic turns off after \(idleText). "
                    + "iOS shows an orange dot while it's on. Audio stays on this iPhone and is deleted once it becomes text."
            ) {
                NumberedRow(number: 1, text: "Tap the mic on the Scrawl keyboard.")
                NumberedRow(number: 2, text: "If the mic is off, Scrawl opens for a moment to turn it on. Tap ◀ to go back.")
                NumberedRow(number: 3, text: "Recording starts when you're back. Tap to finish.", isLast: true)
            }
        }
    }

    var keyboardPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            intro(
                .keyboard,
                title: "Add the Scrawl keyboard",
                body: "In Settings › Apps › Scrawl › Keyboards, turn on Scrawl, then Allow Full Access."
            )
            SetupSection(
                header: "Status",
                footer: "Scrawl checks again when you come back. Full Access shows as on after your first dictation."
            ) {
                SetupRow {
                    Text("Scrawl keyboard")
                } value: {
                    if checklist.isDone(.keyboard) {
                        StatusValue(text: "Added", icon: "checkmark", color: Palette.ready)
                    } else {
                        StatusValue(text: "Not added", icon: "exclamationmark.triangle", color: Palette.caution)
                    }
                }
                SetupRow(isLast: true) {
                    Text("Allow Full Access")
                } value: {
                    // iOS doesn't tell the app; only a dictation proves it.
                    if checklist.hasDictated {
                        StatusValue(text: "On", icon: "checkmark", color: Palette.ready)
                    } else {
                        Text("Not confirmed").foregroundStyle(Palette.ink2)
                    }
                }
            }
            .padding(.bottom, 20)

            HStack(alignment: .top, spacing: 14) {
                IconTile(systemName: "lock")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Why Full Access?")
                        .font(.headline)
                        .foregroundStyle(Palette.ink)
                    Text("It lets the keyboard and the Scrawl app pass your words to each other on this iPhone, "
                        + "and lets the keyboard open Scrawl to turn on the mic. Scrawl has no server, and the keyboard never goes online.")
                        .foregroundStyle(Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    var tryPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            if checklist.hasDictated {
                intro(nil, title: "You're set", body: "In any app, hold the globe key and pick Scrawl, then tap the mic.")
            } else {
                intro(
                    nil,
                    title: "Try a dictation",
                    body: "Tap the box below. Hold the globe key and pick Scrawl, then tap the mic, talk, and tap it again."
                )
            }
            SetupSection(header: "Mic", footer: model.errorMessage) {
                SetupRow(isLast: true) {
                    Text("Scrawl mic")
                } value: {
                    micStatus
                }
            }
            .padding(.bottom, 20)
            TextField("Dictate here", text: $tryText, axis: .vertical)
                .lineLimit(3...6)
                .foregroundStyle(Palette.ink)
                .padding(14)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Palette.separator, lineWidth: 1)
                }
        }
    }

    @ViewBuilder
    var micStatus: some View {
        if model.isArming || model.phase == .loading {
            HStack(spacing: 6) {
                ProgressView()
                Text("Model loading").foregroundStyle(Palette.ink2)
            }
        } else {
            switch model.phase {
            case .idle, .paused:
                Text("Off").foregroundStyle(Palette.ink2)
            case .armed, .loading:
                StatusValue(text: "On", icon: "circle.fill", color: Palette.ready)
            case .capturing:
                StatusValue(text: "Recording", icon: "circle.fill", color: Palette.coralText)
            case .transcribing:
                Text("Transcribing").foregroundStyle(Palette.ink2)
            }
        }
    }
}

/// A grouped card with a small caps header and a footnote, laid out like a settings section.
private struct SetupSection<Content: View>: View {
    let header: String
    var footer: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(header.uppercased())
                .font(.footnote)
                .foregroundStyle(Palette.ink2)
                .padding(.horizontal, 16)
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if let footer {
                Text(footer)
                    .font(.footnote)
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
            }
        }
    }
}

/// A label on the left and a status on the right, with a hairline under it unless it's last.
private struct SetupRow<Label: View, Value: View>: View {
    var isLast = false
    @ViewBuilder let label: () -> Label
    @ViewBuilder let value: () -> Value

    var body: some View {
        HStack {
            label().foregroundStyle(Palette.ink)
            Spacer(minLength: 12)
            value()
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle().fill(Palette.separator).frame(height: 1).padding(.leading, 16)
            }
        }
    }
}

private struct NumberedRow: View {
    let number: Int
    let text: String
    var isLast = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Palette.ink2)
                .frame(width: 24, height: 24)
                .background(Palette.fill3, in: Circle())
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 6 }
            Text(text)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle().fill(Palette.separator).frame(height: 1).padding(.leading, 16)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct StatusValue: View {
    let text: String
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: icon == "circle.fill" ? 8 : 14, weight: .semibold))
            Text(text)
        }
        .foregroundStyle(color)
    }
}

private struct PressFade: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
    }
}
