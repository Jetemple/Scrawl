import DictationBridge
import SwiftUI
import UIKit

@MainActor
final class KeyboardModel: ObservableObject {
    @Published private(set) var mode: KeyboardMode = .needsArm
    @Published private(set) var statusText: String?
    @Published var showsGlobe = true

    private(set) weak var controller: UIInputViewController?
    private let client: KeyboardClient
    private var poll: Timer?

    init(controller: UIInputViewController) {
        self.controller = controller
        client = KeyboardClient(directory: BridgeConstants.appGroupDirectory(), signals: DarwinNotifier())
        client.hasFullAccess = { [weak controller] in controller?.hasFullAccess ?? false }
        client.textBeforeCursor = { [weak controller] in controller?.textDocumentProxy.documentContextBeforeInput }
        client.onInsert = { [weak controller] text in controller?.textDocumentProxy.insertText(text) }
        client.onChange = { [weak self] in self?.sync() }
        client.startListening()
    }

    /// Polls twice a second so a suspended or killed app shows up within the 5 s heartbeat window.
    func becameVisible() {
        client.becameVisible()
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.client.refresh() }
        }
    }

    func becameHidden() {
        poll?.invalidate()
        poll = nil
        client.becameHidden()
        sync()
    }

    private func armURL() -> URL {
        guard let controller else { return BridgeConstants.armURL }
        let host = HostApp.lookUp(from: controller)
        return ArmLink.url(returnTo: host.bundleID, via: host.via)
    }

    func pressMic() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        client.pressMic()
    }

    func releaseMic(openURL: OpenURLAction) {
        guard client.releaseMic() == .openApp else { return }
        openApp(openURL: openURL)
    }

    func abandonMic() {
        client.abandonPress()
    }

    private func openApp(openURL: OpenURLAction) {
        let url = armURL()
        openURL(url) { [weak self] accepted in
            guard let self, !accepted else { return }
            if let controller, AppLauncher.open(url, from: controller) { return }
            client.appDidNotOpen()
        }
    }

    func cancel() {
        client.cancel()
    }

    func insertSpace() {
        controller?.textDocumentProxy.insertText(" ")
    }

    func insertReturn() {
        controller?.textDocumentProxy.insertText("\n")
    }

    func deleteBackward() {
        controller?.textDocumentProxy.deleteBackward()
    }

    private func sync() {
        mode = client.mode
        statusText = client.statusText
    }
}
