import AppKit
import SwiftUI

/// Colors that are the same in every design.
enum Brand {
    static let accent = UI.adaptive(
        "snd.accent",
        light: NSColor(srgbRed: 0.00, green: 0.48, blue: 0.38, alpha: 1),
        dark: NSColor(srgbRed: 0.56, green: 0.96, blue: 0.80, alpha: 1)
    )
    private static let sky = UI.adaptive(
        "snd.sky",
        light: NSColor(srgbRed: 0.23, green: 0.41, blue: 0.78, alpha: 1),
        dark: NSColor(srgbRed: 0.65, green: 0.80, blue: 0.98, alpha: 1)
    )
    /// Volume above 100%.
    static let boost = UI.adaptive(
        "snd.boost",
        light: NSColor(srgbRed: 0.52, green: 0.28, blue: 0.75, alpha: 1),
        dark: NSColor(srgbRed: 0.86, green: 0.62, blue: 0.99, alpha: 1)
    )
    /// Text on a button filled with `accent`.
    static let onAccent = UI.adaptive(
        "snd.onAccent",
        light: .white,
        dark: NSColor(srgbRed: 0.08, green: 0.05, blue: 0.18, alpha: 1)
    )

    static let flow = Gradient(colors: [accent, sky, boost])

    /// Background and symbol of the app icon.
    static let tile = LinearGradient(
        colors: [Color(red: 0.17, green: 0.13, blue: 0.33), Color(red: 0.08, green: 0.05, blue: 0.18)],
        startPoint: .top,
        endPoint: .bottom
    )
    static let mark = Color(red: 0.66, green: 0.95, blue: 0.84)
}

extension ThemePreference {
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark, .soundtacle: return NSAppearance(named: .darkAqua)
        }
    }

    /// Between glass and content, to keep text readable.
    var wash: Color {
        self == .soundtacle ? Color(red: 0.07, green: 0.045, blue: 0.16).opacity(0.84) : Self.neutralWash
    }

    private static let neutralWash = UI.adaptive(
        "snd.wash",
        light: NSColor(white: 0.98, alpha: 0.82),
        dark: NSColor(white: 0.11, alpha: 0.78)
    )
}
