import SwiftUI
import XCTest
@testable import Soundtacle

@MainActor
final class UnfoldTests: XCTestCase {
    private final class Model: ObservableObject {
        @Published var isOpen = false
        @Published var rows = [40.0, 40.0]
    }

    private struct Fold: View {
        @ObservedObject var model: Model
        let onLeave: () -> Void

        var body: some View {
            Unfold(isOpen: model.isOpen) { Color.red.frame(height: 100).onDisappear(perform: onLeave) }.frame(width: 200)
        }
    }

    private struct Rows: View {
        @ObservedObject var model: Model

        var body: some View {
            RowStack(count: Double(model.rows.count)) {
                ForEach(Array(model.rows.enumerated()), id: \.offset) { Color.red.frame(height: $1) }
            }
            .animation(UI.expandAnimation, value: model.rows.count)
            .frame(width: 200)
        }
    }

    override func tearDown() async throws {
        UI.reduceMotion = false
        UI.isPanelHidden = false
    }

    /// Heights of the view in a window until `seconds` are over.
    private func heights(of view: NSHostingView<some View>, for seconds: Double) -> [CGFloat] {
        let end = Date().addingTimeInterval(seconds)
        var heights: [CGFloat] = []
        while Date() < end {
            view.layoutSubtreeIfNeeded()
            heights.append(view.fittingSize.height)
            RunLoop.main.run(until: Date().addingTimeInterval(0.008))
        }
        return heights
    }

    private func show<Content: View>(_ content: Content) -> NSHostingView<Content> {
        let view = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return view
    }

    func testItOpensAndClosesAndThenLetsTheContentGo() {
        UI.reduceMotion = false
        let model = Model()
        var left = false
        let view = show(Fold(model: model) { left = true })
        XCTAssertEqual(heights(of: view, for: 0.05).last, 0)
        model.isOpen = true
        XCTAssertEqual(heights(of: view, for: 1.2).last ?? 0, 100, accuracy: 0.5)
        XCTAssertFalse(left)
        model.isOpen = false
        XCTAssertEqual(heights(of: view, for: 1.2).last ?? 100, 0, accuracy: 0.5)
        XCTAssertTrue(left, "A closed part must not stay behind for the keyboard and VoiceOver")
    }

    func testOpeningAgainWhileItClosesKeepsTheContent() {
        UI.reduceMotion = false
        let model = Model()
        model.isOpen = true
        var left = false
        let view = show(Fold(model: model) { left = true })
        _ = heights(of: view, for: 0.05)
        model.isOpen = false
        _ = heights(of: view, for: 0.1)
        model.isOpen = true
        XCTAssertEqual(heights(of: view, for: 1.2).last ?? 0, 100, accuracy: 0.5)
        XCTAssertFalse(left)
    }

    func testWithReduceMotionItOpensAndClosesAtOnce() {
        UI.reduceMotion = true
        let model = Model()
        var left = false
        let view = show(Fold(model: model) { left = true })
        _ = heights(of: view, for: 0.05)
        model.isOpen = true
        XCTAssertEqual(Set(heights(of: view, for: 0.2).dropFirst()), [100])
        model.isOpen = false
        XCTAssertEqual(Set(heights(of: view, for: 0.2).dropFirst()), [0])
        XCTAssertTrue(left)
    }

    func testTheHeightOfAListEndsWhereItsRowsEnd() {
        UI.reduceMotion = false
        let model = Model()
        let view = show(Rows(model: model))
        XCTAssertEqual(heights(of: view, for: 0.05).last, 82)
        model.rows = [40, 40, 300]
        XCTAssertEqual(heights(of: view, for: 1.2).last ?? 0, 384, accuracy: 0.5)
        model.rows = []
        XCTAssertEqual(heights(of: view, for: 1.2).last ?? 82, 0, accuracy: 0.5)
    }
}
