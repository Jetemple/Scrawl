import DictationBridge
import SwiftUI

/// Test tools. Nothing here is needed for everyday dictation.
struct DeveloperView: View {
    private let appGroupReady = BridgeConstants.appGroupDirectory() != nil

    var body: some View {
        Form {
            SelfTestSection()
                .warmRows()
            Section {
                LabeledContent("App Group", value: appGroupReady ? "OK" : "Missing")
                NavigationLink("Bake-off") {
                    BenchView()
                }
            } header: {
                Text("Diagnostics")
            } footer: {
                Text("The bake-off compares Parakeet with WhisperKit and Apple's own recognizer on your voice.")
            }
            .warmRows()
        }
        .warmGroupedBackground()
        .navigationTitle("Developer")
    }
}
