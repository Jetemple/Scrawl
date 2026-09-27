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

    func tapMic(openURL: OpenURLAction) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        guard client.tapMic() == .openApp else { return }
        openURL(BridgeConstants.armURL) { [weak self] accepted in
            guard let self, !accepted else { return }
            if let controller, AppLauncher.open(BridgeConstants.armURL, from: controller) { return }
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
