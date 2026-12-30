import SwiftUI

/// Drawn on a 24-point grid. The steam is two small tentacles.
struct CoffeeCup: View {
    var size: CGFloat = 24
    var isSteaming = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isSteaming || UI.reduceMotion)) { timeline in
            let time = UI.reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                Self.steam(at: time)
                    .stroke(
                        LinearGradient(gradient: Brand.flow, startPoint: UnitPoint(x: 0.5, y: 0.32), endPoint: .top),
                        style: StrokeStyle(lineWidth: 1.6, lineCap: .round)
                    )
                    .opacity(isSteaming ? 1 : 0)
                Self.cup.fill()
                Self.handle.stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
            }
        }
        .frame(width: 24, height: 24)
        .scaleEffect(size / 24)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static let cup = Path { path in
        path.addPath(Path(
            roundedRect: CGRect(x: 4, y: 9.5, width: 12.5, height: 10),
            cornerRadii: RectangleCornerRadii(topLeading: 1.4, bottomLeading: 5, bottomTrailing: 5, topTrailing: 1.4)
        ))
        path.addRoundedRect(in: CGRect(x: 3, y: 20.8, width: 14.5, height: 1.7), cornerSize: CGSize(width: 0.85, height: 0.85))
    }

    private static let handle = Path { path in
        path.move(to: CGPoint(x: 16.5, y: 11.6))
        path.addCurve(to: CGPoint(x: 15.6, y: 16.6), control1: CGPoint(x: 21, y: 10.8), control2: CGPoint(x: 21, y: 16.6))
    }

    private static func steam(at time: Double) -> Path {
        Path { path in
            for (index, x) in [8.0, 12.5].enumerated() {
                for step in 0...12 {
                    let rise = Double(step) / 12
                    let sway = sin(rise * 4.6 - time * 2.2 + Double(index) * 1.4) * 1.3 * (0.3 + 0.7 * rise)
                    let point = CGPoint(x: x + sway, y: 7.4 - rise * 5.6)
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
        }
    }
}

/// A starfish on the same grid. Its arms sway while the pointer is on it.
struct Starfish: View {
    var size: CGFloat = 24
    var isAwake = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isAwake || UI.reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let shape = Self.shape(at: time, sway: isAwake && !UI.reduceMotion ? 0.13 : 0)
            ZStack {
                shape.fill().opacity(isAwake ? 1 : 0)
                shape.stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: 24, height: 24)
        .rotationEffect(.degrees(isAwake && !UI.reduceMotion ? 72 : 0))
        .scaleEffect(size / 24 * (isAwake ? 1.08 : 1))
        .animation(UI.symbolAnimation, value: isAwake)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static func shape(at time: Double, sway: Double) -> Path {
        func point(_ corner: Double, _ radius: Double, _ offset: Double = 0) -> CGPoint {
            let angle = corner * .pi / 5 - .pi / 2 + offset
            return CGPoint(x: 12 + cos(angle) * radius, y: 12.4 + sin(angle) * radius)
        }
        return Path { path in
            path.move(to: point(-1, 4.3))
            for arm in 0..<5 {
                let corner = Double(arm * 2)
                path.addLine(to: point(corner, 9, sin(time * 3 + corner * 1.3) * sway))
                path.addLine(to: point(corner + 1, 4.3))
            }
            path.closeSubpath()
        }
    }
}

/// A symbol in the footer that shows its label under the pointer.
private struct SupportLink<Symbol: View>: View {
    let title: String
    let url: URL
    var labelEdge = HorizontalEdge.trailing
    @ViewBuilder let symbol: (_ isOpen: Bool) -> Symbol

    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    private var isOpen: Bool { isHovering || isFocused }

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            HStack(spacing: 9) {
                if labelEdge == .leading { label }
                symbol(isOpen).foregroundStyle(Brand.accent)
                if labelEdge == .trailing { label }
            }
            .frame(height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .onHover { isHovering = $0 }
        .clearsHover($isHovering)
        .animation(UI.reduceMotion ? nil : .easeOut(duration: 0.2), value: isOpen)
        .accessibilityLabel(title)
        .accessibilityHint("Opens \(url.host() ?? "a page") in your browser")
    }

    @ViewBuilder
    private var label: some View {
        if isOpen {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .fixedSize()
                .transition(.opacity.combined(with: .offset(x: labelEdge == .trailing ? -6 : 6)))
        }
    }
}

struct CoffeeButton: View {
    var body: some View {
        SupportLink(title: "Support Soundtacle with a Ko-fi", url: ProjectInfo.supportURL) { isOpen in
            CoffeeCup(isSteaming: isOpen)
                .offset(y: isOpen ? 0 : -4)
                .frame(width: 36)
        }
    }
}

struct StarButton: View {
    var body: some View {
        SupportLink(title: "Star Soundtacle on GitHub", url: ProjectInfo.repositoryURL, labelEdge: .leading) { isOpen in
            Starfish(size: 20, isAwake: isOpen).frame(width: 28)
        }
    }
}
