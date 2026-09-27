import SwiftUI

struct SelfTestSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var running = false

    var body: some View {
        Section {
            Button(running ? "Running…" : "Run bridge self-test") {
                running = true
                Task {
                    await model.runBridgeSelfTest()
                    running = false
                }
            }
            .disabled(running || model.phase != .armed)
            if let status = model.selfTestStatus {
                Text(status)
                    .font(.callout.monospaced())
            }
        } header: {
            Text("Self-test")
        } footer: {
            Text("Sends start and stop through the same signals the keyboard uses, then reads the result back.")
        }
    }
}
