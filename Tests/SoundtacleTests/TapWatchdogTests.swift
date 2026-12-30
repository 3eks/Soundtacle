import XCTest
@testable import Soundtacle

final class TapWatchdogTests: XCTestCase {
    func testWatchdogRestartsOnlyAStalledPlayingTap() {
        var dog = TapWatchdog()
        for beat in 1...10 { XCTAssertFalse(dog.check(heartbeat: UInt64(beat), isPlaying: true, elapsed: 1)) }
        for _ in 0..<20 { XCTAssertFalse(dog.check(heartbeat: 10, isPlaying: false, elapsed: 1)) }
        for _ in 0..<3 { XCTAssertFalse(dog.check(heartbeat: 10, isPlaying: true, elapsed: 1)) }
        XCTAssertTrue(dog.check(heartbeat: 10, isPlaying: true, elapsed: 1))
    }

    func testWatchdogBacksOffAndRecovers() {
        var dog = TapWatchdog()
        func secondsUntilRestart() -> Int {
            for second in 1...200 where dog.check(heartbeat: 0, isPlaying: true, elapsed: 1) {
                dog.tapRestarted()
                return second
            }
            return -1
        }
        XCTAssertEqual([secondsUntilRestart(), secondsUntilRestart(), secondsUntilRestart()], [4, 8, 16])
        for _ in 0..<5 { _ = secondsUntilRestart() }
        XCTAssertEqual(secondsUntilRestart(), 60)
        _ = dog.check(heartbeat: 1, isPlaying: true, elapsed: 1)
        for _ in 0..<3 { XCTAssertFalse(dog.check(heartbeat: 1, isPlaying: true, elapsed: 1)) }
        XCTAssertTrue(dog.check(heartbeat: 1, isPlaying: true, elapsed: 1))
    }
}
