import Foundation

/// The default writing style plus one optional override per app, keyed by bundle id. Backed
/// by the App Group's `UserDefaults` in production so the app (which formats) and the keyboard
/// (which shows and changes the current app's style) read the same values.
public final class AppStyleStore: @unchecked Sendable {
    private static let defaultKey = "writingStyle.default"
    private static let overridesKey = "writingStyle.perApp"
    private static let overridePrefix = "writingStyle.perApp."
    private static let removedOverride = "__removed__"
    private static let seededKey = "writingStyle.seeded"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The style for any app without its own. Formal until set.
    public var defaultStyle: WritingStyle {
        get { defaults.string(forKey: Self.defaultKey).flatMap(WritingStyle.init(rawValue:)) ?? .formal }
        set { defaults.set(newValue.rawValue, forKey: Self.defaultKey) }
    }

    public func overrides() -> [String: WritingStyle] {
        var result = (defaults.dictionary(forKey: Self.overridesKey) as? [String: String] ?? [:])
            .compactMapValues(WritingStyle.init(rawValue:))
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix(Self.overridePrefix) {
            let bundleID = String(key.dropFirst(Self.overridePrefix.count))
            guard !bundleID.isEmpty, let rawValue = value as? String else { continue }
            if rawValue == Self.removedOverride {
                result.removeValue(forKey: bundleID)
            } else if let style = WritingStyle(rawValue: rawValue) {
                result[bundleID] = style
            }
        }
        return result
    }

    /// The app's own style if it has one, else the default. Nil means the keyboard couldn't
    /// tell which app it was in.
    public func style(for bundleID: String?) -> WritingStyle {
        guard let bundleID, let style = overrides()[bundleID] else { return defaultStyle }
        return style
    }

    /// Nil removes the app's override so it follows the default again.
    public func setStyle(_ style: WritingStyle?, for bundleID: String) {
        // One key per app avoids cross-process read-modify-write races between the app and keyboard.
        defaults.set(style?.rawValue ?? Self.removedOverride, forKey: Self.overridePrefix + bundleID)
    }

    /// One-time starter overrides: texts read casual, mail and notes read formal. A seed equal
    /// to the current default is skipped, so seeding never changes how any app formats without
    /// leaving a visible override, and a seed Jack removes later never comes back.
    public func ensureSeeded() {
        guard !defaults.bool(forKey: Self.seededKey) else { return }
        let base = defaultStyle
        let seeds: [String: WritingStyle] = [
            "com.apple.MobileSMS": base == .formal ? .casual : base,
            "com.apple.mobilemail": .formal,
            "com.apple.mobilenotes": .formal,
        ]
        let existing = overrides()
        for (bundleID, style) in seeds where style != base && existing[bundleID] == nil {
            setStyle(style, for: bundleID)
        }
        defaults.set(true, forKey: Self.seededKey)
    }

    /// M2b kept the default in the app's own `UserDefaults.standard`. Adopts that value once,
    /// only while this store has no default of its own.
    public func adoptLegacyDefault(_ rawValue: String?) {
        guard defaults.string(forKey: Self.defaultKey) == nil,
              let rawValue,
              let style = WritingStyle(rawValue: rawValue)
        else { return }
        defaultStyle = style
    }
}

public extension WritingStyle {
    /// The keyboard chip's tap order.
    var next: WritingStyle {
        switch self {
        case .formal: .casual
        case .casual: .veryCasual
        case .veryCasual: .formal
        }
    }
}
