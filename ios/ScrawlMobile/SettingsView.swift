import SwiftUI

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
        }
        .navigationTitle("Settings")
    }
}
