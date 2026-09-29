import Foundation

/// Scrawl's brand colors, shared by the iOS keyboard, app, and widgets. The values match the
/// macOS source of truth (`PreferencesPageSupport.accentColor` in AppUI). Stored as plain
/// components so this package stays SwiftUI-free; views build their own `Color`.
public enum ScrawlBrand {
    public struct RGB: Hashable, Sendable {
        public let red: Double
        public let green: Double
        public let blue: Double
    }

    /// The coral-red of the app icon's waveform.
    public static let coral = RGB(red: 0.95, green: 0.36, blue: 0.30)
}
