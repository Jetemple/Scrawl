import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            List {
                MicSection()
                SelfTestSection()
                SetupSection()
            }
            .navigationTitle("Scrawl")
        }
    }
}
