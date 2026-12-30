import SwiftUI

// Containers for everything that opens, closes or changes places. Their layouts
// animate the height itself, so the rows below, the footer and the glass move in
// the same frame.

/// Shows its content by growing to its height, and hides it the same way.
struct Unfold<Content: View>: View {
    let isOpen: Bool
    let content: Content

    /// The content stays until the animation is over.
    @State private var isPresent: Bool
    /// The current `isOpen`, for animations that began earlier.
    @State private var isWanted: Bool

    init(isOpen: Bool, @ViewBuilder content: () -> Content) {
        self.isOpen = isOpen
        self.content = content()
        _isPresent = State(initialValue: isOpen)
        _isWanted = State(initialValue: isOpen)
    }

    var body: some View {
        UnfoldLayout(progress: isOpen ? 1 : 0) {
            if isOpen || isPresent { content.transition(.identity) }
        }
        .clipped()
        .opacity(isOpen ? 1 : 0)
        .allowsHitTesting(isOpen)
        .transaction(value: isOpen) { transaction in
            transaction.animation = UI.expandAnimation
            // `.logicallyComplete` comes before the spring has settled.
            transaction.addAnimationCompletion(criteria: .removed) { settle() }
        }
        .onChange(of: isOpen) { _, isOpen in
            isWanted = isOpen
            if isOpen || UI.expandAnimation == nil { isPresent = isOpen }
        }
        .onReceive(NotificationCenter.default.publisher(for: .panelDidClose)) { _ in settle() }
    }

    private func settle() {
        if !isWanted { isPresent = false }
    }
}

struct UnfoldLayout: Layout {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let full = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? full.width, height: full.height * max(0, progress))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// Rows below each other. The height follows the animated `count`.
struct RowStack: Layout {
    var count: Double
    var spacing: CGFloat = 2

    var animatableData: Double {
        get { count }
        set { count = newValue }
    }

    /// From the height before the last change to the one after it.
    struct Journey {
        var rows: Int?
        var height: CGFloat = 0
        var distance: CGFloat = 0
        var countToGo: Double = 0
    }

    func makeCache(subviews: Subviews) -> Journey { Journey() }
    /// The default would create a new cache.
    func updateCache(_ cache: inout Journey, subviews: Subviews) {}

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Journey) -> CGSize {
        let row = ProposedViewSize(width: proposal.width, height: nil)
        let full = max(0, subviews.reduce(-spacing) { $0 + $1.sizeThatFits(row).height + spacing })
        let countToGo = count - Double(subviews.count)
        if cache.rows != subviews.count {
            cache.distance = cache.rows == nil ? 0 : cache.height - full
            cache.countToGo = countToGo
            cache.rows = subviews.count
        }
        let share = cache.countToGo == 0 ? 0 : countToGo / cache.countToGo
        cache.height = max(0, full + cache.distance * share)
        return CGSize(width: proposal.width ?? UI.popupWidth, height: cache.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Journey) {
        let row = ProposedViewSize(width: bounds.width, height: nil)
        var y = bounds.minY
        for subview in subviews {
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: row)
            y += subview.sizeThatFits(row).height + spacing
        }
    }
}

/// Two pages in one place. The second comes in from the right.
struct PageSwitch<First: View, Second: View>: View {
    let showsSecond: Bool
    let first: First
    let second: Second

    @State private var hasFirst: Bool
    @State private var hasSecond: Bool
    @State private var wantsSecond: Bool

    init(showsSecond: Bool, @ViewBuilder first: () -> First, @ViewBuilder second: () -> Second) {
        self.showsSecond = showsSecond
        self.first = first()
        self.second = second()
        _hasFirst = State(initialValue: !showsSecond)
        _hasSecond = State(initialValue: showsSecond)
        _wantsSecond = State(initialValue: showsSecond)
    }

    var body: some View {
        PageLayout(progress: showsSecond ? 1 : 0) {
            if !showsSecond || hasFirst {
                first
                    .modifier(PageFade(presence: showsSecond ? 0 : 1))
                    .layoutValue(key: PageLayout.IsSecond.self, value: false)
                    .allowsHitTesting(!showsSecond)
                    .transition(.modifier(active: PageFade(presence: 0), identity: PageFade(presence: 1)))
            }
            if showsSecond || hasSecond {
                second
                    .modifier(PageFade(presence: showsSecond ? 1 : 0))
                    .layoutValue(key: PageLayout.IsSecond.self, value: true)
                    .allowsHitTesting(showsSecond)
                    .transition(.modifier(active: PageFade(presence: 0), identity: PageFade(presence: 1)))
            }
        }
        .transaction(value: showsSecond) { transaction in
            transaction.animation = UI.pageAnimation
            transaction.addAnimationCompletion(criteria: .removed) { settle() }
        }
        .onChange(of: showsSecond) { _, showsSecond in
            wantsSecond = showsSecond
            if UI.pageAnimation == nil { settle() } else { (hasFirst, hasSecond) = (true, true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .panelDidClose)) { _ in settle() }
    }

    private func settle() {
        (hasFirst, hasSecond) = (!wantsSecond, wantsSecond)
    }
}

struct PageLayout: Layout {
    struct IsSecond: LayoutValueKey { static let defaultValue = false }

    static let travel: CGFloat = 18
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let page = ProposedViewSize(width: proposal.width, height: nil)
        let first = subviews.first { !$0[IsSecond.self] }?.sizeThatFits(page)
        let second = subviews.first { $0[IsSecond.self] }?.sizeThatFits(page)
        guard let from = first ?? second, let to = second ?? first else { return .zero }
        return CGSize(width: proposal.width ?? to.width, height: from.height + (to.height - from.height) * progress)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            let x = subview[IsSecond.self] ? Self.travel * (1 - progress) : -Self.travel * progress
            subview.place(
                at: CGPoint(x: bounds.minX + x, y: bounds.minY),
                proposal: ProposedViewSize(width: bounds.width, height: nil)
            )
        }
    }
}

/// Fades one page out before the other fades in.
private struct PageFade: ViewModifier, Animatable {
    var presence: Double

    var animatableData: Double {
        get { presence }
        set { presence = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(max(0, presence * 1.8 - 0.8))
    }
}

/// As tall as its content up to `limit`, then it scrolls with soft edges.
struct FittingScrollView<Content: View>: View {
    let limit: CGFloat
    @ViewBuilder let content: Content

    private struct Edges: Equatable {
        var top = false
        var bottom = false
    }
    @State private var hidden = Edges()

    var body: some View {
        ScrollView(.vertical) { content }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: Edges.self) { geometry in
                let below = geometry.contentSize.height - geometry.containerSize.height - geometry.contentOffset.y
                return Edges(top: geometry.contentOffset.y > 1, bottom: below > 1)
            } action: { hidden = $1 }
            .mask {
                VStack(spacing: 0) {
                    edge(isSoft: hidden.top, from: .top)
                    Color.black
                    edge(isSoft: hidden.bottom, from: .bottom)
                }
                .animation(UI.hoverAnimation, value: hidden)
            }
            .frame(maxHeight: limit)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func edge(isSoft: Bool, from side: UnitPoint) -> some View {
        LinearGradient(
            colors: [.black.opacity(isSoft ? 0 : 1), .black],
            startPoint: side, endPoint: side == .top ? .bottom : .top
        )
        .frame(height: 18)
    }
}
