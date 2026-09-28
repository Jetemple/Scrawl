import DictationBridge
import XCTest

final class ArmLinkTests: XCTestCase {
    func testURLWithAReturnableID() {
        let url = ArmLink.url(returnTo: "com.apple.mobilenotes", via: "controller")
        XCTAssertEqual(url.absoluteString, "scrawl://arm?returnTo=com.apple.mobilenotes&via=controller")
    }

    func testNilBundleIDFallsBackToTheBareArmURL() {
        XCTAssertEqual(ArmLink.url(returnTo: nil, via: "none"), BridgeConstants.armURL)
    }

    func testScrawlsOwnIDIsNeverReturnable() {
        let url = ArmLink.url(returnTo: "com.jetemple.scrawl.mobile", via: "controller")
        XCTAssertEqual(url, BridgeConstants.armURL)
    }

    func testRoundTrip() {
        let url = ArmLink.url(returnTo: "com.apple.MobileSMS", via: "parent")
        XCTAssertTrue(ArmLink.isArm(url))
        XCTAssertEqual(ArmLink.returnBundleID(in: url), "com.apple.MobileSMS")
        XCTAssertEqual(ArmLink.via(in: url), "parent")
    }

    func testRejectsOtherHosts() {
        XCTAssertFalse(ArmLink.isArm(URL(string: "scrawl://somewhereElse")!))
        XCTAssertFalse(ArmLink.isArm(URL(string: "https://arm")!))
    }

    func testRejectsMalformedIDs() {
        XCTAssertFalse(ArmLink.isReturnable("nodothere"))
        XCTAssertFalse(ArmLink.isReturnable("has a space.app"))
        XCTAssertFalse(ArmLink.isReturnable("semi;colon.app"))
        XCTAssertFalse(ArmLink.isReturnable(""))
    }
}
