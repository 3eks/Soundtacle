import SwiftUI

/// A fader whose filled part is a tentacle that swims with the sound.
struct TentacleFader: View {
    /// Position from 0 to 1.
    let value: Double
    /// Rounds a dragged position to the next stop.
    var snap: (_ position: Double, _ step: SliderStep) -> Double = { position, _ in position }
    /// The next stop above or below the current position.
    var next: (_ up: Bool, _ step: SliderStep) -> Double = { _, _ in 0 }
    var onChange: (Double) -> Void = { _ in }
    /// Position of 100% for faders that can boost.
    var unity: Double?
    var isMuted = false
    var isLive = false
    /// Level (0...1), read once per frame.
    var level: () -> Double? = { nil }
    var step = SliderStep.ten
    let label: String
    let valueText: String
    var onReset: (() -> Void)?

    static let height: CGFloat = 24
    fileprivate static let thumb: CGFloat = 14

    @State private var swell = Swell()
    @State private var isAtRest = true
    @State private var isDragging = false
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, Self.thumb + 1)
            Tentacle(
                position: value,
                grown: isDragging ? 2 : (isHovering ? 1 : 0),
                unity: unity,
                isMuted: isMuted,
                isPaused: isAtRest && !isMoving,
                swell: swell,
                level: isMoving ? level : { nil }
            )
            // The thumb glides to a step. Fine control follows the pointer.
            .animation(currentStep == .fine ? nil : UI.quickAnimation, value: value)
            .animation(UI.quickAnimation, value: isHovering)
            .animation(UI.quickAnimation, value: isDragging)
            .contentShape(Rectangle())
            .gesture(drag(width: width))
            .simultaneousGesture(TapGesture(count: 2).onEnded { onReset?() })
        }
        .frame(height: Self.height)
        .task(id: isMoving) {
            if isMoving {
                isAtRest = false
            } else if !isAtRest {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { isAtRest = true }
            }
        }
        .overlay(
            Capsule()
                .strokeBorder(Brand.accent, lineWidth: 1.5)
                .padding(.horizontal, -4)
                .opacity(isFocused ? 1 : 0)
        )
        .onHover { isHovering = $0 }
        .clearsHover($isHovering)
        .modifier(SidewaysScroll(isHovering: isHovering) { move(up: $0) })
        .focusable(interactions: .activate)
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { move(up: false); return .handled }
        .onKeyPress(.rightArrow) { move(up: true); return .handled }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(valueText)
        .accessibilityActions {
            if let onReset { Button("Reset to 100 Percent", action: onReset) }
        }
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(up: true)
            case .decrement: move(up: false)
            @unknown default: break
            }
        }
    }

    private var isMoving: Bool { isLive && !isMuted && !UI.reduceMotion }

    // MARK: - Input

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                // A stray click must not jump to 400%.
                guard isDragging || abs(gesture.translation.width) > 2 else { return }
                isDragging = true
                let position = Double((gesture.location.x - Self.thumb / 2) / (width - Self.thumb))
                set(snap(min(max(position, 0), 1), currentStep))
            }
            .onEnded { _ in isDragging = false }
    }

    private var currentStep: SliderStep {
        NSEvent.modifierFlags.contains(.option) ? .fine : step
    }

    private func move(up: Bool) { set(next(up, currentStep)) }

    private func set(_ position: Double) {
        guard abs(position - value) > 0.0001 else { return }
        if isDragging {
            let pattern: NSHapticFeedbackManager.FeedbackPattern = position == unity ? .alignment : .levelChange
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        }
        onChange(position)
    }

    /// Height of the wave (0...1). Rises quickly and falls slowly.
    final class Swell {
        private(set) var height: CGFloat = 0
        private var lastTime: Double?

        func follow(_ level: Double, at time: Double) {
            let elapsed = min(max(time - (lastTime ?? time), 0), 0.1)
            lastTime = time
            // The exponent lifts quiet sound.
            let target = level < 0.002 ? 0 : CGFloat(pow(min(level, 1), 0.35))
            let reaction = target > height ? 0.18 : 0.55
            height += (target - height) * CGFloat(1 - exp(-elapsed / reaction))
            if target == 0, height < 0.01 { height = 0 }
        }
    }
}

private struct Tentacle: View, Animatable {
    var position: Double
    var grown: CGFloat
    let unity: Double?
    let isMuted: Bool
    let isPaused: Bool
    let swell: TentacleFader.Swell
    let level: () -> Double?

    private static let thumb = TentacleFader.thumb

    var animatableData: AnimatablePair<Double, CGFloat> {
        get { AnimatablePair(position, grown) }
        set { (position, grown) = (newValue.first, newValue.second) }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: isPaused)) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSinceReferenceDate
                swell.follow(level() ?? 0, at: time)
                draw(in: &context, size: size, time: time)
            }
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, time: Double) {
        let middle = size.height / 2
        let start = Self.thumb / 2
        let end = size.width - Self.thumb / 2
        let x = start + (end - start) * CGFloat(min(max(position, 0), 1))

        var track = Path()
        track.move(to: CGPoint(x: min(x + Self.thumb / 2, end), y: middle))
        track.addLine(to: CGPoint(x: end, y: middle))
        context.stroke(track, with: .color(UI.track), style: StrokeStyle(lineWidth: 3, lineCap: .round))

        if let unity {
            let tick = start + (end - start) * CGFloat(unity)
            context.fill(
                Path(roundedRect: CGRect(x: tick - 0.75, y: middle + 7, width: 1.5, height: 4), cornerRadius: 0.75),
                with: .color(.primary.opacity(0.35))
            )
        }

        let flow: GraphicsContext.Shading = isMuted
            ? .color(.primary.opacity(0.28))
            : .linearGradient(Brand.flow, startPoint: CGPoint(x: start, y: 0), endPoint: CGPoint(x: end, y: 0))

        if x - start > 2 {
            // Full level reaches the height of the thumb.
            let swing = 6.5 * swell.height
            context.opacity = 0.35 * swell.height
            for strand in [Strand.upper, .lower] {
                context.stroke(
                    strand.centerLine(from: start, to: x, middle: middle, swing: swing, time: time),
                    with: flow,
                    style: StrokeStyle(lineWidth: 1.2, lineCap: .round)
                )
            }
            context.opacity = 1
            context.fill(Strand.main.body(from: start, to: x, middle: middle, swing: swing, time: time), with: flow)
        }

        let radius = Self.thumb / 2 - 1 + grown / 2
        let circle = Path(ellipseIn: CGRect(x: x - radius, y: middle - radius, width: radius * 2, height: radius * 2))
        var shadowed = context
        shadowed.addFilter(.shadow(color: .black.opacity(0.28), radius: 2, y: 1))
        shadowed.fill(circle, with: .color(.white))
        context.stroke(circle, with: flow, lineWidth: 2.5)
    }

    /// One wave. All strands meet at both ends.
    private struct Strand {
        let wavelength: CGFloat
        let speed: Double
        let phase: Double
        let scale: CGFloat

        static let main = Strand(wavelength: 62, speed: 3.1, phase: 0, scale: 0.72)
        static let upper = Strand(wavelength: 47, speed: 4.3, phase: 1.9, scale: 1.0)
        static let lower = Strand(wavelength: 79, speed: 2.4, phase: 4.0, scale: 0.95)

        private func y(_ x: CGFloat, _ start: CGFloat, _ end: CGFloat, _ swing: CGFloat, _ time: Double) -> CGFloat {
            let progress = (x - start) / max(end - start, 1)
            // Short tentacles swing less.
            let reach = min(1, (end - start) / 60)
            let envelope = sin(.pi * progress) * reach
            return sin(Double(x / wavelength) * 2 * .pi - time * speed + phase) * swing * scale * envelope
        }

        func centerLine(from start: CGFloat, to end: CGFloat, middle: CGFloat, swing: CGFloat, time: Double) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: start, y: middle))
            for x in stride(from: start, through: end, by: 3) {
                path.addLine(to: CGPoint(x: x, y: middle + y(x, start, end, swing, time)))
            }
            return path
        }

        /// Outline that narrows toward the thumb.
        func body(from start: CGFloat, to end: CGFloat, middle: CGFloat, swing: CGFloat, time: Double) -> Path {
            var upper: [CGPoint] = []
            var lower: [CGPoint] = []
            for x in stride(from: start, through: end, by: 2) {
                let half = 3.1 - 1.7 * (x - start) / max(end - start, 1)
                let center = middle + y(x, start, end, swing, time)
                upper.append(CGPoint(x: x, y: center - half))
                lower.append(CGPoint(x: x, y: center + half))
            }
            var path = Path()
            path.addLines(upper + lower.reversed())
            path.closeSubpath()
            path.addEllipse(in: CGRect(x: start - 3.1, y: middle - 3.1, width: 6.2, height: 6.2))
            return path
        }
    }
}

/// One step per notch of a sideways swipe, or of the scroll wheel with Option.
struct SidewaysScroll: ViewModifier {
    let isHovering: Bool
    let onStep: (_ up: Bool) -> Void

    @State private var monitor: Any?
    @State private var travelled = 0.0
    /// The monitor outlives this view value, so it needs the latest `onStep`.
    @State private var latest = Latest()

    private final class Latest {
        var onStep: (Bool) -> Void = { _ in }
    }

    func body(content: Content) -> some View {
        latest.onStep = onStep
        return content
            .onChange(of: isHovering) { _, hovering in
                remove()
                guard hovering else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
                    let isSideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
                    guard isSideways || event.modifierFlags.contains(.option) else { return event }
                    guard event.momentumPhase.isEmpty else { return nil }
                    if event.phase == .began { travelled = 0 }
                    travelled += Double(isSideways ? event.scrollingDeltaX : event.scrollingDeltaY)
                    let notch = event.hasPreciseScrollingDeltas ? 14.0 : 1
                    if abs(travelled) >= notch {
                        latest.onStep(travelled > 0)
                        travelled = 0
                    }
                    return nil
                }
            }
            .onDisappear(perform: remove)
    }

    private func remove() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        travelled = 0
    }
}
