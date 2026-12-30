import CoreAudio
import XCTest
@testable import Soundtacle

/// Uses a switch of Core Audio that belongs to this process alone, so no
/// device is needed and nothing audible changes.
final class PropertyListenerTests: XCTestCase {
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private let queue = DispatchQueue(label: "listener-test")
    private var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyUnloadingIsAllowed,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    /// Flips the switch and waits until a listener had time to answer.
    private func flip() throws {
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        try XCTSkipUnless(AudioObjectGetPropertyData(system, &address, 0, nil, &size, &value) == noErr, "No audio system")
        value = value == 0 ? 1 : 0
        try XCTSkipUnless(AudioObjectSetPropertyData(system, &address, 0, nil, size, &value) == noErr, "No audio system")
        Thread.sleep(forTimeInterval: 0.2)
        queue.sync {}
    }

    func testListenerHearsAChangeAndEndsWhenReleased() throws {
        var calls = 0
        var listener = PropertyListener(system, kAudioHardwarePropertyUnloadingIsAllowed, queue: queue) { calls += 1 }
        try XCTSkipIf(listener == nil, "No audio system")
        try flip()
        XCTAssertEqual(calls, 1)

        listener = nil
        try flip()
        XCTAssertEqual(calls, 1, "A released listener must stay silent")
    }

    func testListeningAgainDoesNotCountTwice() throws {
        var calls = 0
        for _ in 0..<3 {
            let listener = PropertyListener(system, kAudioHardwarePropertyUnloadingIsAllowed, queue: queue) { calls += 1 }
            try XCTSkipIf(listener == nil, "No audio system")
            try flip()
        }
        XCTAssertEqual(calls, 3)
    }

    func testAMissingPropertyGivesNoListener() {
        XCTAssertNil(PropertyListener(AudioObjectID(kAudioObjectUnknown), kAudioDevicePropertyMute, queue: queue) {})
    }
}
