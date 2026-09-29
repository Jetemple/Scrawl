import AppIntents
import Foundation

/// Where `ArmMicIntent` reaches the app. `ScrawlMobileApp.init` sets it; it stays nil in the
/// widget extension, which also compiles this file so the control can name the intent.
@MainActor
enum MicIntentRouter {
    static var arm: (@MainActor () async throws -> Void)?
}

enum MicIntentError: Error, CustomLocalizedStringResourceConvertible {
    /// iOS ran the intent in the widget extension, which has no mic. Distinct wording so the
    /// device spike can tell this apart from the app simply not being ready.
    case notInApp
    case notReady
    case failed(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notInApp: "Scrawl can't turn on the mic from here."
        case .notReady: "Open Scrawl once, then try again."
        case let .failed(message): "\(message)"
        }
    }
}

/// Turns the Scrawl mic on from the Action Button, Control Center, or the Lock Screen,
/// without opening Scrawl. As an `AudioRecordingIntent` it must show a Live Activity while
/// recording; arming publishes `.loading`, which starts one.
struct ArmMicIntent: AudioRecordingIntent {
    static let title: LocalizedStringResource = "Turn On Scrawl Mic"
    static let description = IntentDescription("Turns on the Scrawl mic so you can dictate with the Scrawl keyboard.")

    @MainActor
    func perform() async throws -> some IntentResult {
        guard Bundle.main.bundleIdentifier == "com.jetemple.scrawl.mobile" else { throw MicIntentError.notInApp }
        guard let arm = MicIntentRouter.arm else { throw MicIntentError.notReady }
        try await arm()
        return .result()
    }
}
