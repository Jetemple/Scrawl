import DictationBridge
import XCTest

final class SetupChecklistTests: XCTestCase {
    private func checklist(
        model: Bool = false,
        microphone: Bool = false,
        keyboard: Bool = false,
        dictated: Bool = false
    ) -> SetupChecklist {
        SetupChecklist(modelReady: model, microphoneAllowed: microphone, keyboardAdded: keyboard, hasDictated: dictated)
    }

    func testAFreshInstallStartsWithTheModel() {
        let fresh = checklist()

        XCTAssertEqual(fresh.nextStep, .model)
        XCTAssertFalse(fresh.isComplete)
        XCTAssertEqual(SetupChecklist.Step.allCases.filter(fresh.isDone), [])
    }

    func testEachFinishedStepMovesToTheNextOne() {
        XCTAssertEqual(checklist(model: true).nextStep, .microphone)
        XCTAssertEqual(checklist(model: true, microphone: true).nextStep, .keyboard)
        XCTAssertEqual(checklist(model: true, microphone: true, keyboard: true).nextStep, .tryIt)
    }

    func testAStepDoneOutOfOrderStaysDone() {
        let keyboardFirst = checklist(keyboard: true)

        XCTAssertTrue(keyboardFirst.isDone(.keyboard))
        XCTAssertEqual(keyboardFirst.nextStep, .model)
    }

    func testTryingADictationNeedsTheModelAndTheMic() {
        XCTAssertFalse(checklist(model: true, keyboard: true).canTryDictation)
        XCTAssertFalse(checklist(microphone: true, keyboard: true).canTryDictation)
        XCTAssertTrue(checklist(model: true, microphone: true, keyboard: true).canTryDictation)
    }

    func testTryingDoesNotWaitForTheKeyboardCheck() {
        // The keyboard check reads a system preference; if iOS ever stops reporting it, the
        // last step still has to be reachable.
        XCTAssertTrue(checklist(model: true, microphone: true).canTryDictation)
    }

    func testADictationProvesTheKeyboardIsSetUp() {
        let dictated = checklist(model: true, microphone: true, dictated: true)

        XCTAssertTrue(dictated.isDone(.keyboard))
        XCTAssertTrue(dictated.isDone(.tryIt))
        XCTAssertNil(dictated.nextStep)
        XCTAssertTrue(dictated.isComplete)
    }

    func testADictationDoesNotHideAMissingModelOrMic() {
        // History can outlive a deleted model or a revoked permission.
        let dictated = checklist(dictated: true)

        XCTAssertEqual(dictated.nextStep, .model)
        XCTAssertFalse(dictated.isComplete)
    }

    func testTheScrawlKeyboardIsFoundAmongTheEnabledKeyboards() {
        XCTAssertTrue(SetupChecklist.keyboardIsAdded(enabledKeyboards: [
            "en_US@sw=QWERTY;hw=Automatic",
            "emoji@sw=Emoji",
            "com.jetemple.scrawl.mobile.keyboard",
        ]))
    }

    func testOtherKeyboardsAreNotMistakenForScrawl() {
        XCTAssertFalse(SetupChecklist.keyboardIsAdded(enabledKeyboards: [
            "en_US@sw=QWERTY;hw=Automatic",
            "com.example.other.keyboard",
            "com.jetemple.scrawl.mobile.keyboards",
        ]))
        XCTAssertFalse(SetupChecklist.keyboardIsAdded(enabledKeyboards: []))
        XCTAssertFalse(SetupChecklist.keyboardIsAdded(enabledKeyboards: nil))
    }

    func testSetupShowsOnAFirstLaunch() {
        XCTAssertTrue(SetupChecklist.shouldPresent(dismissedBefore: false, hasDictated: false))
    }

    func testSetupStaysAwayOnceDismissed() {
        XCTAssertFalse(SetupChecklist.shouldPresent(dismissedBefore: true, hasDictated: false))
    }

    func testSetupStaysAwayFromSomeoneWhoAlreadyDictates() {
        XCTAssertFalse(SetupChecklist.shouldPresent(dismissedBefore: false, hasDictated: true))
    }
}
