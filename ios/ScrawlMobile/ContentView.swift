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
                    Text("Compare Parakeet with WhisperKit on your own voice.")
                }
                SetupSection()
            }
            .navigationTitle("Scrawl")
        }
    }
}
