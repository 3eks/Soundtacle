import AppKit
import SwiftUI
import XCTest
@testable import Soundtacle

/// Sends real mouse events to the fader and the equalizer curve.
@MainActor
final class FaderTests: XCTestCase {
    private let music = AudioApp.test("music")
    private var mixer: MixerController!
    private var window: NSWindow!

    override func setUp() {
        _ = NSApplication.shared
        mixer = .forTests(apps: [music])
    }

    override func tearDown() {
        window?.orderOut(nil)
    }

    private func show(_ view: some View, width: CGFloat, height: CGFloat) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environmentObject(mixer).frame(width: width, height: height, alignment: .top))
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }

    /// `y` counts from the top.
    private func mouse(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat, clicks: Int = 1) {
        let event = NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: window.frame.height - y), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: clicks, pressure: 1
        )!
        window.sendEvent(event)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }

    /// A row whose fader starts at x = 55 and is 214 points wide, so its knob
    /// travels 200 points.
    private func showRow() {
        show(AppRowView(app: music, isExpanded: false) {}, width: 277, height: 60)
    }

    private let faderY: CGFloat = 44

    func testADragStopsAtSteps() {
        showRow()
        var seen: Set<Double> = []
        mouse(.leftMouseDown, x: 162, y: faderY)
        for x in stride(from: CGFloat(159), through: 102, by: -3) {
            mouse(.leftMouseDragged, x: x, y: faderY)
            seen.insert(mixer.setting(for: music).volume)
        }
        mouse(.leftMouseUp, x: 102, y: faderY)
        XCTAssertGreaterThan(seen.count, 4)
        for volume in seen { XCTAssertEqual(volume, SliderStep.ten.snap(volume: volume), accuracy: 1e-9) }
        XCTAssertEqual(mixer.setting(for: music).volume, 0.4, accuracy: 1e-9)
    }

    private struct Wheel: View {
        @State var value = 1.0
        @State var isHovering = false
        let report: (Double) -> Void
        var body: some View {
            Color.clear
                .modifier(SidewaysScroll(isHovering: isHovering) { value = SliderStep.ten.next(after: value, up: $0) })
                .onAppear { isHovering = true }
                .onChange(of: value) { report(value) }
        }
    }

    func testTheWheelKeepsMoving() throws {
        var values: [Double] = []
        show(Wheel { values.append($0) }, width: 100, height: 40)
        for _ in 0..<3 {
            let notch = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 0, wheel2: -2, wheel3: 0))
            NSApp.postEvent(try XCTUnwrap(NSEvent(cgEvent: notch)), atStart: false)
            while let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.1), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(values.last ?? 1, 0.7, accuracy: 1e-9)
    }

    func testADoubleClickResets() {
        mixer.setVolume(0.3, for: music)
        showRow()
        for clicks in [1, 2] {
            mouse(.leftMouseDown, x: 92, y: faderY, clicks: clicks)
            mouse(.leftMouseUp, x: 92, y: faderY, clicks: clicks)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(mixer.setting(for: music).volume, 1)
    }

    func testDraggingTheCurveMovesOneBandInWholeSteps() {
        let app = music
        show(CurveEditor(gains: EQSettings().gains, isActive: true, step: .ten) { [mixer] in
            mixer!.setGain($1, band: $0, for: app)
        }, width: 370, height: 130)
        let middle = CurveEditor.height / 2
        mouse(.leftMouseDown, x: 203, y: middle)
        mouse(.leftMouseUp, x: 203, y: middle)
        XCTAssertTrue(mixer.setting(for: music).eq.isFlat, "A click alone changes nothing")
        mouse(.leftMouseDown, x: 203, y: middle)
        for offset in stride(from: CGFloat(4), through: 24, by: 4) { mouse(.leftMouseDragged, x: 230, y: middle - offset) }
        mouse(.leftMouseUp, x: 230, y: middle - 24)
        let gains = mixer.setting(for: music).eq.gains
        let changed = gains.filter { $0 != 0 }
        XCTAssertEqual(changed.count, 1)
        XCTAssertEqual(changed.first ?? 0, 6, accuracy: 1.01)
        XCTAssertEqual(changed.first, changed.first?.rounded())
    }

    func testTheTentacleIsStraightInSilenceAndCalmWithSound() {
        let swell = TentacleFader.Swell()
        var time = 0.0
        func run(_ level: Double, seconds: Double) -> [CGFloat] {
            stride(from: 0, to: seconds, by: 1 / 60).map { _ in
                time += 1 / 60
                swell.follow(level, at: time)
                return swell.height
            }
        }
        XCTAssertEqual(run(0, seconds: 1).max(), 0)
        let rising = run(0.5, seconds: 1)
        XCTAssertEqual(rising.last!, 0.78, accuracy: 0.05)
        XCTAssertLessThan(zip(rising, rising.dropFirst()).map { abs($1 - $0) }.max()!, 0.08, "No jumps between frames")
        XCTAssertEqual(run(0, seconds: 3).last, 0, "It comes to rest")
        XCTAssertGreaterThan(run(0.035, seconds: 2).last!, 0.28, "Quiet music still shows")
        XCTAssertEqual(run(0.001, seconds: 3).last, 0, "Noise does not")
    }

    func testNothingAboveAnOpeningRowMoves() throws {
        UI.reduceMotion = false
        mixer = .forTests(apps: [music], devices: [.test("mac", isDefault: true)])
        let state = PanelState()
        let content = MixerView().environmentObject(state).environmentObject(UpdateChecker(defaults: makeDefaults()))
        let size = NSSize(width: UI.popupWidth + 2 * PanelWindow.shadowRoom, height: 800)
        let view = NSHostingView(rootView: PanelSurface(content: content).environmentObject(mixer))
        view.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view

        func picture(from top: CGFloat, height: CGFloat) throws -> Data {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            let area = NSRect(x: 0, y: view.isFlipped ? top : size.height - top - height, width: size.width, height: height)
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: area))
            view.cacheDisplay(in: area, to: bitmap)
            return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        }
        _ = try picture(from: 0, height: 80)
        let header = try picture(from: 0, height: 80), below = try picture(from: 200, height: 300)
        XCTAssertNotEqual(header, try picture(from: 720, height: 80), "The panel begins at the top")
        state.expandedApp = music.id
        for _ in 0..<8 { XCTAssertEqual(try picture(from: 0, height: 80), header) }
        XCTAssertNotEqual(try picture(from: 200, height: 300), below, "The row did open")
    }

    func testEveryPageLaysOut() {
        let state = PanelState()
        for change in [{}, { state.expandedApp = "music" }, { state.showsDevices = true }, { state.showsSettings = true }] as [() -> Void] {
            state.reset()
            change()
            let view = NSHostingView(rootView: MixerView()
                .environmentObject(mixer).environmentObject(state)
                .environmentObject(UpdateChecker(defaults: makeDefaults())))
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertEqual(view.fittingSize.width, UI.popupWidth)
            XCTAssertGreaterThan(view.fittingSize.height, 150)
        }
    }
}
