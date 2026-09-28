import Foundation

/// Human names for the bundle ids Scrawl records. iOS has no public API for another app's
/// name, so this asks `LSApplicationProxy` (private, every step guarded to fail safe to nil),
/// then a short built-in table.
@MainActor
enum AppNames {
    private static let known: [String: String] = [
        "com.apple.MobileSMS": "Messages",
        "com.apple.mobilemail": "Mail",
        "com.apple.mobilenotes": "Notes",
        "com.apple.mobilesafari": "Safari",
        "com.apple.reminders": "Reminders",
        "com.google.Gmail": "Gmail",
        "com.tinyspeck.chatlyio": "Slack",
        "net.whatsapp.WhatsApp": "WhatsApp",
        "org.whispersystems.signal": "Signal",
        "ph.telegra.Telegraph": "Telegram",
        "com.hammerandchisel.discord": "Discord",
        "com.openai.chat": "ChatGPT",
        "com.anthropic.claude": "Claude",
        "com.linkedin.LinkedIn": "LinkedIn",
        "com.microsoft.Office.Outlook": "Outlook",
        "com.atebits.Tweetie2": "X",
        "com.burbn.instagram": "Instagram",
    ]

    private static var cache: [String: String?] = [:]

    /// Nil when neither the system nor the table knows the app.
    static func name(for bundleID: String?) -> String? {
        guard let bundleID else { return nil }
        if let cached = cache[bundleID] { return cached }
        let resolved = systemName(for: bundleID) ?? known[bundleID]
        cache.updateValue(resolved, forKey: bundleID)
        return resolved
    }

    static func displayName(for bundleID: String) -> String {
        name(for: bundleID) ?? bundleID
    }

    private static func systemName(for bundleID: String) -> String? {
        guard let proxyClass = NSClassFromString("LSApplicationProxy") as AnyObject? else { return nil }
        let proxySelector = NSSelectorFromString("applicationProxyForIdentifier:")
        guard proxyClass.responds(to: proxySelector),
              let proxy = proxyClass.perform(proxySelector, with: bundleID)?.takeUnretainedValue() as? NSObject
        else { return nil }
        let nameSelector = NSSelectorFromString("localizedName")
        guard proxy.responds(to: nameSelector),
              let name = proxy.perform(nameSelector)?.takeUnretainedValue() as? String,
              !name.isEmpty
        else { return nil }
        return name
    }
}
