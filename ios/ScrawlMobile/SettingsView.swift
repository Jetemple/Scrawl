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
                Picker("Writing style", selection: $model.writingStyle) {
                    ForEach(WritingStyle.allCases, id: \.self) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Casual and Very Casual drop the final period so a dictation reads like a text. Casual only does this up to 10 sentences; Very Casual has no limit. Formal keeps every period.")
            }
            Section {
                NavigationLink("Dictionary") {
                    DictionaryView(store: model.transcription.dictionary)
                }
            } footer: {
                Text("Add words the model consistently gets wrong.")
            }
        }
        .navigationTitle("Settings")
    }
}
