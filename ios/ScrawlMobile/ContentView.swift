import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            List {
                MicSection()
                ModelSection()
                SelfTestSection()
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
        }
    }
}
