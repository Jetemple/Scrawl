import Foundation

/// The first-run steps and which of them are done. The app fills in the four facts; this decides
/// what to show.
public struct SetupChecklist: Equatable, Sendable {
    public enum Step: Int, CaseIterable, Sendable {
        case model
        case microphone
        case keyboard
        case tryIt
    }

    public var modelReady: Bool
    public var microphoneAllowed: Bool
    /// Scrawl is in the system's list of enabled keyboards.
    public var keyboardAdded: Bool
    /// A dictation has become text at least once.
    public var hasDictated: Bool

    public init(modelReady: Bool, microphoneAllowed: Bool, keyboardAdded: Bool, hasDictated: Bool) {
        self.modelReady = modelReady
        self.microphoneAllowed = microphoneAllowed
        self.keyboardAdded = keyboardAdded
        self.hasDictated = hasDictated
    }

    public func isDone(_ step: Step) -> Bool {
        switch step {
        case .model: modelReady
        case .microphone: microphoneAllowed
        // A dictation can only arrive through the keyboard, so it counts even if the system
        // list doesn't show the keyboard.
        case .keyboard: keyboardAdded || hasDictated
        case .tryIt: hasDictated
        }
    }

    /// The first step still to do, nil when all four are done.
    public var nextStep: Step? {
        Step.allCases.first { !isDone($0) }
    }

    public var isComplete: Bool {
        nextStep == nil
    }

    /// The mic needs the model and the permission. It doesn't wait for the keyboard check, so
    /// the last step stays reachable if iOS stops reporting enabled keyboards.
    public var canTryDictation: Bool {
        modelReady && microphoneAllowed
    }

    /// `enabledKeyboards` is the system's `AppleKeyboards` preference: built-in keyboards by
    /// locale, third-party ones by bundle id.
    public static func keyboardIsAdded(enabledKeyboards: [String]?) -> Bool {
        enabledKeyboards?.contains(BridgeConstants.keyboardBundleID) ?? false
    }

    /// Setup opens by itself once: not after it was finished or skipped, and not for someone
    /// who was dictating before this screen existed.
    public static func shouldPresent(dismissedBefore: Bool, hasDictated: Bool) -> Bool {
        !dismissedBefore && !hasDictated
    }
}
