import DictationBridge
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var setup: SetupView.Entry?
    @State private var checkedSetup = false

    var body: some View {
        NavigationStack {
            SettingsView(setup: $setup)
        }
        .tint(Palette.coralText)
        .fullScreenCover(item: $setup) { entry in
            SetupView(entry: entry)
        }
        .onAppear {
            guard !checkedSetup else { return }
            checkedSetup = true
            let firstRun = SetupChecklist.shouldPresent(
                dismissedBefore: UserDefaults.standard.bool(forKey: SetupView.dismissedKey),
                hasDictated: model.lifetimeWords > 0
            )
            if firstRun { setup = .firstRun }
        }
    }
}
