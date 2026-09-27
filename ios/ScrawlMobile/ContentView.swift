import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            List {
                MicSection()
                ModelSection()
                SelfTestSection()
                HistorySection()
                SetupSection()
            }
            .navigationTitle("Scrawl")
        }
    }
}
