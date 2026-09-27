import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            List {
                SetupSection()
            }
            .navigationTitle("Scrawl")
        }
    }
}
