import AppKit
import XCTest
@testable import Soundtacle

extension XCTestCase {
    /// Empty defaults for one test. A path as the name keeps the file in the
    /// temporary folder and out of the user's preferences.
    func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: NSTemporaryDirectory() + "soundtacle-test-\(UUID().uuidString)")!
    }
}

extension AudioApp {
    static func test(_ id: String, playing: Bool = true) -> AudioApp {
        AudioApp(id: id, name: id, bundleID: nil, icon: NSImage(), processObjectIDs: [1], playingProcessObjectIDs: playing ? [1] : [])
    }
}

extension OutputDeviceInfo {
    static func test(_ uid: String, isDefault: Bool = false) -> OutputDeviceInfo {
        OutputDeviceInfo(uid: uid, name: uid.uppercased(), deviceID: 1, isDefault: isDefault, volume: 0.5, isMuted: false)
    }
}
