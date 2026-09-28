import DictationBridge
import Foundation

/// Live Activity display preferences. Keys live in the App Group so ScrawlWidgets reads what
/// Settings writes; everything defaults to true (the full activity) until Jack turns it down.
enum LiveActivitySettings {
    static let enabledKey = "liveActivity.enabled"
    static let countdownKey = "liveActivity.countdown"
    static let snippetKey = "liveActivity.snippet"

    static var groupDefaults: UserDefaults {
        UserDefaults(suiteName: BridgeConstants.appGroupID) ?? .standard
    }

    static var isEnabled: Bool {
        groupDefaults.object(forKey: enabledKey) as? Bool ?? true
    }

    static var showsCountdown: Bool {
        groupDefaults.object(forKey: countdownKey) as? Bool ?? true
    }

    static var showsSnippet: Bool {
        groupDefaults.object(forKey: snippetKey) as? Bool ?? true
    }

    static func setEnabled(_ value: Bool) {
        groupDefaults.set(value, forKey: enabledKey)
    }

    static func setShowsCountdown(_ value: Bool) {
        groupDefaults.set(value, forKey: countdownKey)
    }

    static func setShowsSnippet(_ value: Bool) {
        groupDefaults.set(value, forKey: snippetKey)
    }
}
