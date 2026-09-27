import DictationBridge
import XCTest

final class DarwinNotifierTests: XCTestCase {
    private func uniqueNamespace() -> String {
        "com.jetemple.scrawl.tests.\(UUID().uuidString)"
    }

    func testObserverReceivesPostedSignal() {
        let notifier = DarwinNotifier(namespace: uniqueNamespace())
        let received = expectation(description: "startCapture delivered")
        notifier.observe(.startCapture) { received.fulfill() }

        notifier.post(.startCapture)

        wait(for: [received], timeout: 2)
    }

    func testObserverIgnoresOtherSignals() {
        let notifier = DarwinNotifier(namespace: uniqueNamespace())
        let wrongSignal = expectation(description: "stopCapture must not fire")
        wrongSignal.isInverted = true
        notifier.observe(.stopCapture) { wrongSignal.fulfill() }

        notifier.post(.startCapture)

        wait(for: [wrongSignal], timeout: 0.5)
    }

    func testSignalCrossesNotifierInstances() {
        let namespace = uniqueNamespace()
        let sender = DarwinNotifier(namespace: namespace)
        let receiver = DarwinNotifier(namespace: namespace)
        let received = expectation(description: "resultReady delivered to the other instance")
        receiver.observe(.resultReady) { received.fulfill() }

        sender.post(.resultReady)

        wait(for: [received], timeout: 2)
    }

    func testNotificationNameFormat() {
        XCTAssertEqual(BridgeSignal.stateChanged.notificationName(namespace: "ns"), "ns.stateChanged")
    }

    func testArmURLMatchesSchemeAndHost() {
        XCTAssertEqual(BridgeConstants.armURL.scheme, BridgeConstants.urlScheme)
        XCTAssertEqual(BridgeConstants.armURL.host, BridgeConstants.armHost)
    }
}
