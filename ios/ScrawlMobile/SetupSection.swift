import DictationBridge
import SwiftUI
import UIKit

struct SetupSection: View {
    @Environment(\.openURL) private var openURL
    private let appGroupReady = BridgeConstants.appGroupDirectory() != nil

    var body: some View {
        Section {
            Label("Open Settings below, tap Keyboards, and turn on Scrawl.", systemImage: "keyboard")
            Label("Turn on Allow Full Access so the keyboard can reach this app.", systemImage: "lock.open")
            Label("In any text field, hold the globe key and pick Scrawl.", systemImage: "globe")
            LabeledContent("App Group", value: appGroupReady ? "OK" : "Missing")
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
        } header: {
            Text("Setup")
        } footer: {
            Text("Full Access lets the keyboard signal this app. Your audio and text stay on this iPhone.")
        }
    }
}
