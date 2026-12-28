import AVFoundation
import DictationBridge
import SwiftUI
import UIKit
import WritingStyle

/// The app's one screen: whether dictation works right now, then plain rows for everything else.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openURL) private var openURL
    @Binding var setup: SetupView.Entry?
    @State private var micPermission = AVAudioApplication.shared.recordPermission
    @State private var keyboardAdded = false

    var body: some View {
        List {
            Section {
                if model.justArmedFromKeyboard {
                    Label(goBackText, systemImage: "arrow.up.left")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.coralText)
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 10, trailing: 4))
                }
                ReadinessCard(readiness: readiness, perform: perform)
                    .listRowInsets(EdgeInsets())
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            Section {
                ValueRow(
                    title: model.selectedEngine.displayName,
                    icon: "cpu",
                    value: model.modelStatusText,
                    valueColor: model.modelStatusIsProblem ? Palette.caution : Palette.ink2
                ) {
                    SpeechModelView()
                }
            } header: {
                Text("Speech model")
            } footer: {
                Text("Runs on this iPhone. Other models download once, over Wi-Fi.")
            }
            .warmRows()
            .listRowSeparator(.hidden)

            Section {
                ValueRow(title: "Turn off mic after", icon: "power", value: AppModel.idleText(model.idleMinutes)) {
                    IdleTimeoutView()
                }
                ValueRow(title: "Writing style", icon: "textformat", value: model.writingStyle.displayName) {
                    WritingStyleView()
                }
                ValueRow(title: "Live Activity", icon: "capsule", value: model.liveActivityEnabled ? "On" : "Off") {
                    LiveActivityView()
                }
                Toggle(isOn: $model.returnsToPreviousApp) {
                    RowLabel(title: "Go back automatically", icon: "arrow.left", detail: "Experimental · depends on iOS")
                }
                .tint(Palette.ready)
            } header: {
                Text("Dictation")
            }
            .warmRows()
            .listRowSeparator(.hidden)

            Section {
                ValueRow(title: "Dictionary", icon: "book", value: dictionaryCountText) {
                    DictionaryView(store: model.transcription.dictionary)
                }
            } header: {
                Text("Vocabulary")
            } footer: {
                Text("Names, jargon and acronyms Scrawl should spell your way.")
            }
            .warmRows()
            .listRowSeparator(.hidden)

            Section {
                ValueRow(title: "History", icon: "clock", value: model.history.isEmpty ? "None" : "Last 100") {
                    HistoryView()
                }
                ValueRow(title: "Didn't finish", icon: "arrow.clockwise", value: unfinishedText) {
                    UnfinishedView()
                }
            } header: {
                Text("Privacy & History")
            } footer: {
                Text("No account. Audio and text never leave this iPhone.")
            }
            .warmRows()
            .listRowSeparator(.hidden)

            Section {
                Button {
                    setup = .fromStart
                } label: {
                    RowLabel(title: "Setup guide", icon: "checklist")
                }
                ShareLink(item: DiagnosticsLog.shared.fileURL) {
                    RowLabel(title: "Share diagnostics", icon: "square.and.arrow.up", detail: "Never includes what you said")
                }
                NavigationLink {
                    DeveloperView()
                } label: {
                    RowLabel(title: "Developer", icon: "hammer")
                }
            } footer: {
                Text(versionText)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 8)
            }
            .warmRows()
            .listRowSeparator(.hidden)
        }
        .warmGroupedBackground()
        .navigationTitle("Scrawl")
        .onAppear(perform: refreshSetup)
        // Coming back from Settings is the moment the keyboard and mic answers can change.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refreshSetup()
        }
        .onChange(of: setup) { _, entry in
            if entry == nil { refreshSetup() }
        }
    }

    private var readiness: Readiness {
        Readiness.resolve(
            phase: model.phase,
            isArming: model.isArming,
            checklist: SetupChecklist(
                modelReady: model.modelState == .ready,
                microphoneAllowed: micPermission == .granted,
                keyboardAdded: keyboardAdded,
                hasDictated: model.lifetimeWords > 0
            ),
            microphoneDenied: micPermission == .denied,
            hostMessage: model.hostMessage,
            errorMessage: model.errorMessage
        )
    }

    private func perform(_ action: Readiness.Action) {
        switch action {
        case .turnOn:
            Task { await model.arm() }
        case .turnOff:
            model.disarm()
        case .setUp:
            setup = .nextStep
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        case .busy:
            break
        }
    }

    private var goBackText: String {
        model.phase == .loading
            ? "Tap ◀ in the top-left corner to go back. You can dictate while the model loads."
            : "Tap ◀ in the top-left corner to go back."
    }

    private func refreshSetup() {
        micPermission = AVAudioApplication.shared.recordPermission
        keyboardAdded = SetupChecklist.keyboardIsAdded(
            enabledKeyboards: UserDefaults.standard.stringArray(forKey: "AppleKeyboards")
        )
    }

    private var dictionaryCountText: String {
        let store = model.transcription.dictionary
        let count = store.terms().count + store.entries().count
        return count == 1 ? "1 word" : "\(count) words"
    }

    private var unfinishedText: String {
        switch model.unfinished.count {
        case 0: "None"
        case 1: "1 clip"
        case let count: "\(count) clips"
        }
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Scrawl \(version) (\(build))"
    }
}

private extension AppModel {
    var modelStatusIsProblem: Bool {
        if case .failed = modelState { return true }
        return modelState == .missing
    }
}

/// The default style. The keyboard's style chip gives the current app its own.
struct WritingStyleView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            Section {
                Picker("Writing style", selection: $model.writingStyle) {
                    ForEach(WritingStyle.allCases, id: \.self) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } footer: {
                Text("The default for apps without their own style; the Aa chip on the keyboard sets one for the app you're in. "
                    + "Casual drops the final period on dictations up to 10 sentences. "
                    + "Very Casual drops it at any length and lowercases everything. Formal leaves the text as spoken.")
            }
            .warmRows()
            Section {
                Text(WritingStyleFormatter.apply(style: model.writingStyle, to: WritingStyle.previewSource))
                    .foregroundStyle(Palette.ink2)
            } header: {
                Text("Preview")
            }
            .warmRows()
        }
        .warmGroupedBackground()
        .navigationTitle("Writing Style")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension AppModel {
    static func idleText(_ minutes: Int) -> String {
        minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }
}

struct IdleTimeoutView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            Section {
                Picker("Turn off mic after", selection: $model.idleMinutes) {
                    ForEach(AppModel.idleChoices, id: \.self) { minutes in
                        Text(AppModel.idleText(minutes)).tag(minutes)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } footer: {
                Text("Counted from your last dictation. Turning the mic off keeps the speech model loaded. "
                    + "Swiping Scrawl away unloads it, and the next start takes about 20 seconds.")
            }
            .warmRows()
        }
        .warmGroupedBackground()
        .navigationTitle("Turn Off Mic After")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LiveActivityView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            Section {
                Toggle("Show mic status", isOn: $model.liveActivityEnabled)
                if model.liveActivityEnabled {
                    Toggle("Show timers", isOn: $model.liveActivityCountdown)
                    Toggle("Show last dictation", isOn: $model.liveActivitySnippet)
                }
            } footer: {
                Text("The mic's status in the Dynamic Island and on the Lock Screen. Turning it off hides the activity; dictation keeps working.")
            }
            .warmRows()
        }
        .tint(Palette.ready)
        .warmGroupedBackground()
        .navigationTitle("Live Activity")
        .navigationBarTitleDisplayMode(.inline)
    }
}
