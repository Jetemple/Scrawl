import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationStack {
            List {
                MicSection()
                // The model section only appears before the first download finishes; after
                // that there is nothing to pick, so the main screen stays mic + history.
                if model.modelState != .ready {
                    ModelSection()
                }
                UnfinishedSection()
                HistorySection()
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
