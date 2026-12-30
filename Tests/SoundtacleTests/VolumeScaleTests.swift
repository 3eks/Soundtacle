import XCTest
@testable import Soundtacle

final class VolumeScaleTests: XCTestCase {
    func testPositionAndVolumeMatch() {
        XCTAssertEqual(VolumeScale.position(for: 1), VolumeScale.unity)
        XCTAssertEqual(VolumeScale.position(for: 4), 1, accuracy: 1e-9)
        for index in 0...40 {
            let volume = Double(index) / 10
            XCTAssertEqual(VolumeScale.volume(at: VolumeScale.position(for: volume)), volume, accuracy: 1e-9)
        }
    }

    func testDraggingLandsOnSteps() {
        XCTAssertEqual(SliderStep.ten.snap(volume: 0.34), 0.3)
        XCTAssertEqual(SliderStep.ten.snap(volume: 0.96), 1)
        XCTAssertEqual(SliderStep.ten.snap(volume: 1.4), 1.5)
        XCTAssertEqual(SliderStep.twenty.snap(volume: 0.34), 0.4)
        XCTAssertEqual(SliderStep.fine.snap(volume: 0.344), 0.34)
        XCTAssertEqual(SliderStep.ten.snap(volume: 7), 4)
        XCTAssertEqual(SliderStep.ten.snap(balance: -0.04), 0)
        XCTAssertEqual(SliderStep.ten.snap(gain: 3.4), 3)
        XCTAssertEqual(SliderStep.twenty.snap(gain: 3.4), 4)
    }

    /// Every step size must reach both ends and stop at 100% in between.
    func testStepsWalkUpAndDownWithoutGettingStuck() {
        for step in SliderStep.allCases {
            var up = [0.0]
            while up.last! < 4, up.count < 500 { up.append(step.next(after: up.last!, up: true)) }
            XCTAssertEqual(up.last!, 4, "\(step)")
            XCTAssertTrue(up.contains { abs($0 - 1) < 1e-9 }, "\(step)")
            var down = [4.0]
            while down.last! > 0, down.count < 500 { down.append(step.next(after: down.last!, up: false)) }
            XCTAssertEqual(down.count, up.count, "\(step)")
            for (a, b) in zip(up, down.reversed()) { XCTAssertEqual(a, b, accuracy: 1e-9) }
        }
    }

    func testAStepFromBetweenGoesToTheNearestStop() {
        XCTAssertEqual(SliderStep.ten.next(after: 0.34, up: true), 0.4, accuracy: 1e-9)
        XCTAssertEqual(SliderStep.ten.next(after: 0.34, up: false), 0.3, accuracy: 1e-9)
        XCTAssertEqual(SliderStep.twenty.next(after: 0.95, up: true), 1, accuracy: 1e-9)
        XCTAssertEqual(SliderStep.ten.next(after: 1.1, up: false), 1, accuracy: 1e-9)
    }
}
