import SwiftUI

struct IconButton: View {
    let systemName: String
    var size: CGFloat = 26
    var iconSize: CGFloat = 12
    /// For a state that is switched on.
    var tint: Color?
    /// Shows the circle without the pointer too.
    var isFilled = false
    /// Degrees, for an arrow that opens something.
    var turn = 0.0
    var hover = HoverMotion.none
    var help: String
    var action: () -> Void

    enum HoverMotion {
        case none
        case turn(Double)
        case nudge(x: CGFloat)
    }

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .semibold))
                .contentTransition(UI.reduceMotion ? .identity : .symbolEffect(.replace))
                .foregroundStyle(tint ?? (isHovering ? Color.primary : Color.secondary))
                // Only the movement springs, not the color.
                .animation(UI.symbolAnimation) { $0.rotationEffect(.degrees(hoverTurn)).offset(x: hoverNudge) }
                .rotationEffect(.degrees(turn))
                .frame(width: size, height: size)
                .background(Circle().fill(fill))
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .onHover { isHovering = $0 }
        .clearsHover($isHovering)
        .help(help)
        .accessibilityLabel(help)
        .animation(UI.quickAnimation, value: systemName)
        .animation(UI.quickAnimation, value: isHovering)
        .animation(UI.expandAnimation, value: turn)
    }

    private var hoverTurn: Double {
        if isHovering, case .turn(let degrees) = hover { return degrees }
        return 0
    }

    private var hoverNudge: CGFloat {
        if isHovering, case .nudge(let x) = hover { return x }
        return 0
    }

    private var fill: Color {
        guard let tint else { return isHovering ? UI.badgeFillHover : .clear }
        if isFilled { return tint.opacity(isHovering ? 0.22 : 0.15) }
        return isHovering ? tint.opacity(0.16) : .clear
    }
}

struct MuteButtonView: View {
    let isMuted: Bool
    let level: Double
    let targetName: String
    let action: () -> Void

    private var symbol: String {
        if isMuted || level <= 0.001 { return "speaker.slash.fill" }
        if level < 0.5 { return "speaker.wave.1.fill" }
        if level <= 1.001 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    var body: some View {
        IconButton(
            systemName: symbol,
            size: 24,
            tint: isMuted ? UI.danger : nil,
            help: isMuted ? "Unmute \(targetName)" : "Mute \(targetName)",
            action: action
        )
    }
}

/// Label for a changed setting in an app row.
struct TagView: View {
    let text: String
    var symbol: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 3) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 8, weight: .bold))
            }
            Text(text)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(tint.opacity(0.14)))
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct PillButtonStyle: ButtonStyle {
    var tint: Color = .primary
    var isFilled = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(isFilled ? AnyShapeStyle(Color.white) : AnyShapeStyle(tint))
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Capsule().fill(isFilled ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.11))))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

/// Stereo balance from -1 (left) to 1 (right). A double-click centers it.
struct BalanceSlider: View {
    @Binding var value: Double
    var step = SliderStep.ten
    var isActive: Bool = true
    var label: String
    var valueDescription: String

    @State private var isDragging = false
    @State private var isHovering = false

    private func move(_ direction: Double) {
        value = step.snap(balance: value + direction * Double(step.rawValue) / 100)
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let knob: CGFloat = 12
            let drawn: CGFloat = isDragging ? 15 : (isHovering ? 13.5 : 12)
            let usable = max(width - knob, 1)
            let position = CGFloat((min(max(value, Balance.range.lowerBound), Balance.range.upperBound) + 1) / 2)
            let center = knob / 2 + usable * position
            let middle = knob / 2 + usable * 0.5
            let height = geometry.size.height

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(UI.track)
                    .frame(width: width, height: 4)
                Capsule()
                    .fill(Brand.accent.opacity(isActive ? 1 : 0.35))
                    .frame(width: max(abs(center - middle), 0), height: 4)
                    .offset(x: min(center, middle))
                Rectangle()
                    .fill(Color.primary.opacity(0.40))
                    .frame(width: 1.5, height: 8)
                    .offset(x: middle - 0.75)
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.14), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.30), radius: isDragging ? 3 : 2, y: 1)
                    .frame(width: drawn, height: drawn)
                    .offset(x: center - drawn / 2)
            }
            .frame(width: width, height: height, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        isDragging = true
                        let raw = Double((gesture.location.x - knob / 2) / usable) * 2 - 1
                        let isFine = NSEvent.modifierFlags.contains(.option)
                        let next = (isFine ? .fine : step).snap(balance: raw)
                        if abs(next - value) > 0.0001 {
                            value = next
                        }
                    }
                    .onEnded { _ in isDragging = false }
            )
            .simultaneousGesture(
                TapGesture(count: 2).onEnded { value = 0 }
            )
        }
        .frame(height: 18)
        .opacity(isActive ? 1 : 0.65)
        .onHover { isHovering = $0 }
        .clearsHover($isHovering)
        .focusable(interactions: .activate)
        .onKeyPress(.leftArrow) { move(-1); return .handled }
        .onKeyPress(.rightArrow) { move(1); return .handled }
        .animation(UI.quickAnimation, value: isHovering)
        .animation(UI.quickAnimation, value: isDragging)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(valueDescription)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(1)
            case .decrement: move(-1)
            @unknown default: break
            }
        }
    }
}
