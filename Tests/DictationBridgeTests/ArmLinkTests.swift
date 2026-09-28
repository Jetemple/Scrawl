import DictationBridge
import XCTest

final class ArmLinkTests: XCTestCase {
    func testURLWithAReturnableID() {
        let url = ArmLink.url(returnTo: "com.apple.mobilenotes", via: "controller")
        XCTAssertEqual(url.absoluteString, "scrawl://arm?returnTo=com.apple.mobilenotes&via=controller")
    }

    func testNilBundleIDFallsBackToViaOnly() {
        let url = ArmLink.url(returnTo: nil, via: "none")
        XCTAssertEqual(url.absoluteString, "scrawl://arm?via=none")
        XCTAssertTrue(ArmLink.isArm(url))
        XCTAssertNil(ArmLink.returnBundleID(in: url))
        XCTAssertEqual(ArmLink.via(in: url), "none")
    }

    func testFailureStagesSurviveWithoutAReturnableID() {
        let url = ArmLink.url(returnTo: nil, via: "controller-no-pid-parent-no-pkservice")
        XCTAssertTrue(ArmLink.isArm(url))
        XCTAssertNil(ArmLink.returnBundleID(in: url))
        XCTAssertEqual(ArmLink.via(in: url), "controller-no-pid-parent-no-pkservice")
    }

    func testScrawlsOwnIDIsNeverReturnable() {
        let url = ArmLink.url(returnTo: "com.jetemple.scrawl.mobile", via: "controller")
        XCTAssertEqual(url.absoluteString, "scrawl://arm?via=controller")
        XCTAssertNil(ArmLink.returnBundleID(in: url))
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

    func testReturnBundleIDRejectsUntrustedMalformedValues() {
        let url = URL(string: "scrawl://arm?returnTo=has%20a%20space.app")!

        XCTAssertNil(ArmLink.returnBundleID(in: url))
    }

    func testReturnBundleIDRejectsScrawlsOwnIDsFromExternalURLs() {
        let url = URL(string: "scrawl://arm?returnTo=com.jetemple.scrawl.attacker")!

        XCTAssertNil(ArmLink.returnBundleID(in: url))
    }

    func testRejectsMalformedIDs() {
        XCTAssertFalse(ArmLink.isReturnable("nodothere"))
        XCTAssertFalse(ArmLink.isReturnable("has a space.app"))
        XCTAssertFalse(ArmLink.isReturnable("semi;colon.app"))
        XCTAssertFalse(ArmLink.isReturnable(""))
    }
}
