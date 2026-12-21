import SwiftUI
import UIKit

/// Colour tokens from DESIGN.md. Dark is the default look; each
/// token follows the system appearance.
extension Color {
    private static func token(dark: UInt32, light: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? UIColor(hex: light) : UIColor(hex: dark) })
    }

    static let bg = token(dark: 0x16171A, light: 0xF4F1EA)
    static let surface = token(dark: 0x1F2126, light: 0xFFFFFF)
    static let line = token(dark: 0x2E3138, light: 0xDDD8CC)
    static let ink = token(dark: 0xECE8DF, light: 0x1B1C1F)
    /// DESIGN's dust (dark) and muted (light).
    static let inkMuted = token(dark: 0x949AA3, light: 0x63676E)
    /// Signal as a fill (primary buttons): graphite text sits on it.
    static let signalFill = token(dark: 0xF2C230, light: 0xE6AC00)
    /// Signal as text or a thin mark (Signal Ink in light).
    static let signalInk = token(dark: 0xF2C230, light: 0x7F5F00)
    /// Faults. Chrome shows these; go and stop stay on set buttons.
    static let danger = token(dark: 0xE5484D, light: 0xC8323A)
    /// Text on a signal fill: graphite in both themes.
    static let graphite = Color(uiColor: UIColor(hex: 0x16171A))
    static let zone1 = token(dark: 0x7D8590, light: 0x7D8590)
    static let zone2 = token(dark: 0x4F8FD9, light: 0x2F6FB9)
    static let zone3 = token(dark: 0x45B07A, light: 0x2A8A57)
    static let zone4 = token(dark: 0xF2A33A, light: 0xC77A12)
    static let zone5 = token(dark: 0xE5484D, light: 0xC8323A)
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension Font {
    /// Condensed face for headings. Scales with Dynamic Type from `style`.
    static func heading(_ style: Font.TextStyle = .title2, weight: Font.Weight = .semibold) -> Font {
        .system(style, weight: weight).width(.condensed)
    }

    /// Numerals that don't jitter as they change. Scales with Dynamic Type.
    static func numeral(_ style: Font.TextStyle = .title, weight: Font.Weight = .semibold) -> Font {
        .system(style, weight: weight).width(.condensed).monospacedDigit()
    }
}
