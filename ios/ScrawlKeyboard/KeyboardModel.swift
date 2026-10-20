import DictationBridge
import SwiftUI
import UIKit
import WritingStyle

@MainActor
final class KeyboardModel: ObservableObject {
    @Published private(set) var mode: KeyboardMode = .needsArm
    /// The latest hint or problem, shown in the status chip in place of the mic state.
    @Published private(set) var notice: String?
    @Published private(set) var micOffReason: String?
    @Published private(set) var micIsPaused = false
    @Published private(set) var lastRequestFailed = false
    /// True while the last dictation is still right before the cursor, so the undo key shows.
    @Published private(set) var canUndo = false
    @Published var showsGlobe = true
    /// The current app's style, or nil when the chip should hide (no full access or unknown app).
    @Published private(set) var appStyle: WritingStyle?
    /// True when the current app has its own style rather than following the default.
    @Published private(set) var appStyleIsCustom = false

    private(set) weak var controller: UIInputViewController?
    private let client: KeyboardClient
    private var poll: Timer?
    private var deleteTimer: Timer?
    private var deletePressedAt: Date?
    private let styles = UserDefaults(suiteName: BridgeConstants.appGroupID).map(AppStyleStore.init(defaults:))
    private var host: HostApp.Lookup?
    private var hostLookups = 0

    init(controller: UIInputViewController) {
        self.controller = controller
        client = KeyboardClient(directory: BridgeConstants.appGroupDirectory(), signals: DarwinNotifier())
        client.hasFullAccess = { [weak controller] in controller?.hasFullAccess ?? false }
        client.textBeforeCursor = { [weak controller] in controller?.textDocumentProxy.documentContextBeforeInput }
        client.textAfterCursor = { [weak controller] in controller?.textDocumentProxy.documentContextAfterInput }
        client.hostBundleID = { [weak self] in self?.resolvedHostBundleID() }
        client.onInsert = { [weak controller] text in controller?.textDocumentProxy.insertText(text) }
        client.onDelete = { [weak controller] count in
            for _ in 0..<count {
                controller?.textDocumentProxy.deleteBackward()
            }
        }
        client.onChange = { [weak self] in self?.sync() }
        client.startListening()
    }

    /// Polls twice a second so a suspended or killed app shows up within the 5 s heartbeat window.
    func becameVisible() {
        client.becameVisible()
        host = nil
        hostLookups = 0
        refreshHost()
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.client.refresh()
                self?.refreshHost()
            }
        }
    }

    func becameHidden() {
        poll?.invalidate()
        poll = nil
        releaseDelete()
        client.becameHidden()
        // The same extension process can be shown in a different app next time.
        host = nil
        appStyle = nil
        appStyleIsCustom = false
        sync()
    }

    private func armURL() -> URL {
        guard let controller else { return BridgeConstants.armURL }
        let host = HostApp.lookUp(from: controller)
        return ArmLink.url(returnTo: host.bundleID, via: host.via)
    }

    /// Finds the host app for the style chip. `controller.parent` may not be wired yet when
    /// `viewWillAppear` runs, so a miss is retried on the next few polls (2 s) and then left alone.
    private func refreshHost() {
        if host?.bundleID == nil, hostLookups < 4, let controller {
            hostLookups += 1
            host = HostApp.lookUp(from: controller)
        }
        syncAppStyle()
    }

    /// The request path tries once more even after the chip gave up: taps are rare, and a
    /// dictation without its app falls back to the default style.
    private func resolvedHostBundleID() -> String? {
        if host?.bundleID == nil, let controller {
            host = HostApp.lookUp(from: controller)
            syncAppStyle()
        }
        return host?.bundleID
    }

    private func syncAppStyle() {
        guard let styles, let bundleID = host?.bundleID, controller?.hasFullAccess == true else {
            appStyle = nil
            appStyleIsCustom = false
            return
        }
        let override = styles.overrides()[bundleID]
        appStyle = override ?? styles.defaultStyle
        appStyleIsCustom = override != nil
    }

    /// Landing on the default clears the override instead of storing a copy of it, so the app
    /// keeps following the default if that changes later.
    func cycleStyle() {
        guard controller?.hasFullAccess == true else {
            syncAppStyle()
            return
        }
        guard let styles, let bundleID = host?.bundleID, let appStyle else { return }
        let next = appStyle.next
        styles.setStyle(next == styles.defaultStyle ? nil : next, for: bundleID)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        syncAppStyle()
    }

    func pressMic() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        client.pressMic()
    }

    func releaseMic(openURL: OpenURLAction) {
        guard client.releaseMic() == .openApp else { return }
        openApp(openURL: openURL)
    }

    func retry(openURL: OpenURLAction) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        client.pressMic()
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

    func undo() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        client.undoInsertion()
    }

    /// The field's text or cursor moved, which can turn the undo key on or off.
    func textChanged() {
        sync()
    }

    /// The ABC key, until the keyboard has its own typing layout.
    func nextKeyboard() {
        controller?.advanceToNextInputMode()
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

    func pressDelete() {
        releaseDelete()
        deletePressedAt = Date()
        deleteBackward()
        scheduleNextDelete(after: DeleteRepeat.initialDelay)
    }

    func releaseDelete() {
        deleteTimer?.invalidate()
        deleteTimer = nil
        deletePressedAt = nil
    }

    private func scheduleNextDelete(after interval: TimeInterval) {
        deleteTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.repeatDelete() }
        }
        if let deleteTimer {
            RunLoop.main.add(deleteTimer, forMode: .common)
        }
    }

    private func repeatDelete() {
        guard let pressedAt = deletePressedAt else { return }
        let heldFor = Date().timeIntervalSince(pressedAt)
        let step = DeleteRepeat.step(heldFor: heldFor)
        switch step.unit {
        case .character:
            deleteBackward()
        case .word:
            let count = WordDeletion.count(before: controller?.textDocumentProxy.documentContextBeforeInput)
            for _ in 0..<count {
                deleteBackward()
            }
        }
        scheduleNextDelete(after: step.next)
    }

    private func sync() {
        mode = client.mode
        notice = client.notice
        micOffReason = client.micOffReason
        micIsPaused = client.micIsPaused
        lastRequestFailed = client.lastRequestFailed
        canUndo = client.canUndoInsertion
    }
}
