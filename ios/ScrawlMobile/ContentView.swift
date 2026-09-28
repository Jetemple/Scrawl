import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            List {
                MicSection()
                ModelSection()
                SelfTestSection()
                UnfinishedSection()
                HistorySection()
                Section {
                    NavigationLink("Bake-off") {
                        BenchView()
                    }
                } footer: {
                    Text("Compare Parakeet with WhisperKit and Apple's own recognizer on your voice.")
                }
                SetupSection()
            }
            .navigationTitle("Scrawl")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
        }
    }
}
