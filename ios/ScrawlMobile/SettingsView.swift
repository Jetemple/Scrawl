import DictionaryStore
import SwiftUI
import WritingStyle

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showsSetup = false

    var body: some View {
        Form {
            Section("Library") {
                NavigationLink {
                    DictionaryView(store: model.transcription.dictionary)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        LabeledContent {
                            Text(dictionaryCountText).foregroundStyle(.secondary)
                        } label: {
                            Label("Dictionary", systemImage: "book.closed")
                        }
                        Text("Words the model consistently gets wrong.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                NavigationLink {
                    AppStylesView()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        LabeledContent {
                            Text(stylesCountText).foregroundStyle(.secondary)
                        } label: {
                            Label("Per-app styles", systemImage: "textformat")
                        }
                        Text("Give individual apps their own writing style.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Picker("Turn off mic after", selection: $model.idleMinutes) {
                    ForEach(AppModel.idleChoices, id: \.self) { minutes in
                        Text(minutes == 1 ? "1 minute" : "\(minutes) minutes").tag(minutes)
                    }
                }
            } header: {
                Text("Dictation")
            } footer: {
                Text("Turning the mic off keeps the speech model loaded. Swiping Scrawl away unloads it, and the next start takes about 20 seconds.")
            }
            Section {
                Toggle("Go back automatically", isOn: $model.returnsToPreviousApp)
            } footer: {
                Text("After arming the mic from the keyboard, return to what you were typing without tapping ◀ yourself.")
            }
            Section {
                Picker("Writing style", selection: $model.writingStyle) {
                    ForEach(WritingStyle.allCases, id: \.self) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                Text(WritingStyleFormatter.apply(style: model.writingStyle, to: WritingStyle.previewSource))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Writing style")
            } footer: {
                Text("The default for apps without their own style. Casual drops the final period on dictations up to 10 sentences. "
                    + "Very Casual drops it at any length and lowercases everything. Formal leaves the text as spoken.")
            }
            Section {
                Toggle("Show mic status", isOn: $model.liveActivityEnabled)
                if model.liveActivityEnabled {
                    Toggle("Show timers", isOn: $model.liveActivityCountdown)
                    Toggle("Show last dictation", isOn: $model.liveActivitySnippet)
                }
            } header: {
                Text("Live Activity")
            } footer: {
                Text("The mic's status in the Dynamic Island and on the Lock Screen. Turning it off hides the activity; dictation keeps working.")
            }
            Section {
                Button {
                    showsSetup = true
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Setup guide", systemImage: "checklist")
                        Text("The speech model, the microphone and the keyboard.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
            }
            Section {
                NavigationLink {
                    DeveloperView()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Developer", systemImage: "hammer")
                        Text("Other speech models, the self-test and the bake-off.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                EmptyView()
            } footer: {
                Text(versionText).frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .navigationTitle("Settings")
        .fullScreenCover(isPresented: $showsSetup) {
            SetupView(isFirstRun: false)
        }
    }

    private var dictionaryCountText: String {
        let store = model.transcription.dictionary
        let count = store.terms().count + store.entries().count
        return count == 1 ? "1 word" : "\(count) words"
    }

    private var stylesCountText: String {
        let count = model.appStyles.overrides().count
        return count == 0 ? "Default for all" : "\(count) custom"
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Scrawl \(version) (\(build))"
    }
}
