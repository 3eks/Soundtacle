import AppKit
import SwiftUI

/// Sizes, surfaces and motion of the panel.
enum UI {
    static let popupWidth: CGFloat = 392
    static let panelRadius: CGFloat = 26
    static let rowRadius: CGFloat = 10
    static let maxContentHeight: CGFloat = 720
    static let contentPadding: CGFloat = 10

    static let danger = Color(nsColor: .systemRed)

    static func adaptive(_ name: String, light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: NSColor.Name(name)) { appearance in
            let kinds: [NSAppearance.Name] = [.accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua, .darkAqua, .aqua]
            let kind = appearance.bestMatch(from: kinds)
            let color = kind == .darkAqua || kind == .accessibilityHighContrastDarkAqua ? dark : light
            // Increase Contrast makes faint lines and surfaces stronger.
            let isHighContrast = kind == .accessibilityHighContrastAqua || kind == .accessibilityHighContrastDarkAqua
            return isHighContrast ? color.withAlphaComponent(min(1, color.alphaComponent * 2.5)) : color
        })
    }

    static let rowHover = adaptive(
        "snd.rowHover",
        light: NSColor.black.withAlphaComponent(0.065),
        dark: NSColor.white.withAlphaComponent(0.08)
    )
    /// Group in the settings.
    static let tileFill = adaptive(
        "snd.tileFill",
        light: NSColor.black.withAlphaComponent(0.04),
        dark: NSColor.white.withAlphaComponent(0.05)
    )

    /// Row with open sound options.
    static let rowExpanded = adaptive(
        "snd.rowExpanded",
        light: NSColor.white.withAlphaComponent(0.55),
        dark: NSColor.white.withAlphaComponent(0.06)
    )
    static let rowExpandedStroke = adaptive(
        "snd.rowExpandedStroke",
        light: NSColor.black.withAlphaComponent(0.07),
        dark: NSColor.white.withAlphaComponent(0.09)
    )

    /// Recessed area, such as the equalizer.
    static let insetFill = adaptive(
        "snd.insetFill",
        light: NSColor.black.withAlphaComponent(0.045),
        dark: NSColor.black.withAlphaComponent(0.22)
    )

    static let hairline = adaptive(
        "snd.hairline",
        light: NSColor.black.withAlphaComponent(0.08),
        dark: NSColor.white.withAlphaComponent(0.10)
    )
    static let badgeFillHover = adaptive(
        "snd.badgeFillHover",
        light: NSColor.black.withAlphaComponent(0.11),
        dark: NSColor.white.withAlphaComponent(0.13)
    )

    static let track = Color.primary.opacity(0.15)

    // MARK: - Motion

    /// Updated by `PanelController`.
    static var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    /// A closed panel changes without animation.
    static var isPanelHidden = false

    static var expandAnimation: Animation? {
        reduceMotion || isPanelHidden ? nil : .smooth(duration: 0.3)
    }

    static var hoverAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.14)
    }

    static var quickAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.12)
    }

    static var symbolAnimation: Animation? {
        reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.35)
    }

    static var pageAnimation: Animation? {
        reduceMotion || isPanelHidden ? nil : .smooth(duration: 0.3)
    }
}

/// The tile of the app icon. The fine edge keeps it visible on dark panels.
struct TileShape: View {
    let radius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Brand.tile)
            .strokeBorder(.white.opacity(0.14), lineWidth: 0.5)
    }
}

struct RowHoverBackground: ViewModifier {
    var hovering: Bool
    var radius: CGFloat = UI.rowRadius

    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(hovering ? UI.rowHover : Color.clear)
        )
    }
}

extension View {
    func rowHover(_ hovering: Bool, radius: CGFloat = UI.rowRadius) -> some View {
        modifier(RowHoverBackground(hovering: hovering, radius: radius))
    }
}

extension Notification.Name {
    static let panelDidClose = Notification.Name("app.soundtacle.panelDidClose")
}

extension View {
    /// Views get no hover event when the panel closes under the pointer.
    func clearsHover(_ isHovering: Binding<Bool>) -> some View {
        onReceive(NotificationCenter.default.publisher(for: .panelDidClose)) { _ in
            isHovering.wrappedValue = false
        }
    }
}

struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.9

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(UI.quickAnimation, value: configuration.isPressed)
    }
}
