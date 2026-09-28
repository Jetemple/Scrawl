import AppIntents
import DictationBridge

/// The Live Activity's Turn Off button. A Darwin notification reaches the app's
/// `DictationHost` whether iOS runs this in the app or in the widget extension.
struct DisarmMicIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Turn Off Scrawl Mic"
    static let description = IntentDescription("Turns off the Scrawl mic. The speech model stays loaded.")

    func perform() async throws -> some IntentResult {
        DarwinNotifier().post(.disarm)
        return .result()
    }
}
