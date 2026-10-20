import DictationBridge
import SwiftUI
import UIKit

/// The warm light and warm dark colors from the Scrawl design system, shared by the keyboard and
/// the app. Coral and graphite are the same in both. Coral only ever means "recording" or the one
/// primary action; problems use `caution`.
enum Palette {
    // Keyboard
    static let tray = dynamic(light: 0xE6E1DA, dark: 0x1A1715)
    /// The idle voice control: a step quieter than a letter key, so the biggest thing on the
    /// keyboard stays calm at rest.
    static let voiceSurface = dynamic(light: 0xFBF8F3, dark: 0x2C2825)
    static let key = dynamic(light: 0xFFFDFA, dark: 0x3C3734)
    static let keyFunction = dynamic(light: 0xCBC3B9, dark: 0x2B2725)
    static let keyPressed = dynamic(light: 0xCBC3B9, dark: 0x57514C)
    /// The 1pt edge under every key, the only shadow in the system.
    static let keyShadow = dynamic(light: 0x3C2D1E, lightAlpha: 0.28, dark: 0x000000, darkAlpha: 0.55)

    // App
    static let background = dynamic(light: 0xF4F1EC, dark: 0x100E0D)
    static let surface = dynamic(light: 0xFFFDFA, dark: 0x1D1A18)
    static let surface2 = dynamic(light: 0xECE7E0, dark: 0x2A2623)
    static let separator = dynamic(light: 0xE2DBD2, dark: 0x2F2A27)
    static let fill3 = dynamic(light: 0x76685C, lightAlpha: 0.14, dark: 0xDCCDBE, darkAlpha: 0.16)

    // Text
    static let ink = dynamic(light: 0x24201D, dark: 0xF4F0EB)
    static let ink2 = dynamic(light: 0x665E57, dark: 0xAEA69E)
    /// About 3:1 on the light tray: decoration and disabled states only.
    static let ink3 = dynamic(light: 0x887F77, dark: 0x857D76)

    // Brand
    static let coral = Color(red: ScrawlBrand.coral.red, green: ScrawlBrand.coral.green, blue: ScrawlBrand.coral.blue)
    /// Coral for words; plain coral is too faint for text on light grounds.
    static let coralText = dynamic(light: 0xB5342A, dark: 0xFF7A6B)
    static let coralSoft = dynamic(light: 0xFBE3DD, dark: 0x3B201C)
    /// Text on a coral fill. White on coral is too faint.
    static let onCoral = Color(hex: 0x1D1D1D)
    static let graphite = Color(hex: 0x1D1D1D)

    // Recording
    static let recordField = dynamic(light: 0x1F1C1A, dark: 0x0D0B0A)
    static let onGraphite = Color(hex: 0xF4F0EB)
    static let onGraphite2 = dynamic(light: 0xB5ACA3, dark: 0xA39A91)

    // Status
    static let ready = dynamic(light: 0x2A8058, dark: 0x4CC28A)
    static let caution = dynamic(light: 0x935300, dark: 0xEEA63E)
    static let cautionSoft = dynamic(light: 0xF6E8D3, dark: 0x33271A)
    static let danger = dynamic(light: 0xC6281D, dark: 0xFF6B60)

    private static func dynamic(light: UInt32, lightAlpha: CGFloat = 1, dark: UInt32, darkAlpha: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: dark, alpha: darkAlpha)
                : UIColor(hex: light, alpha: lightAlpha)
        })
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(uiColor: UIColor(hex: hex, alpha: 1))
    }
}

private extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

extension Font {
    /// SF Rounded, used in exactly three places: the readiness title, the voice control's action
    /// label, and the recording timer.
    static func rounded(_ style: Font.TextStyle, weight: Font.Weight) -> Font {
        .system(style, design: .rounded).weight(weight)
    }
}
