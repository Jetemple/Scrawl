import DictionaryStore
import SwiftUI
import WritingStyle

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Turn off mic after", selection: $model.idleMinutes) {
                    ForEach(AppModel.idleChoices, id: \.self) { minutes in
                        Text(minutes == 1 ? "1 minute" : "\(minutes) minutes").tag(minutes)
                    }
                }
            } footer: {
                Text("Turning the mic off keeps the speech model loaded. Swiping Scrawl away unloads it, and the next start takes about 20 seconds.")
            }
            Section {
                Toggle("Go back automatically", isOn: $model.returnsToPreviousApp)
            } footer: {
                Text("After arming the mic from the keyboard, return to what you were typing without tapping ◀ yourself.")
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
                Picker("Writing style", selection: $model.writingStyle) {
                    ForEach(WritingStyle.allCases, id: \.self) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                NavigationLink("Per-app styles") {
                    AppStylesView()
                }
            } header: {
                Text("Writing style")
            } footer: {
                Text("The default for apps without their own style. Casual drops the final period on dictations up to 10 sentences. "
                    + "Very Casual drops it at any length and lowercases everything. Formal leaves the text as spoken.")
            }
            Section {
                NavigationLink("Dictionary") {
                    DictionaryView(store: model.transcription.dictionary)
                }
            } footer: {
                Text("Add words the model consistently gets wrong.")
            }
            ModelSection()
            SetupSection()
            SelfTestSection()
            Section {
                NavigationLink("Bake-off") {
                    BenchView()
                }
            } header: {
                Text("Bake-off")
            } footer: {
                Text("Compare Parakeet with WhisperKit and Apple's own recognizer on your voice.")
            }
        }
        .navigationTitle("Settings")
    }
}
