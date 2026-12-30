import CoreAudio
import Foundation

/// A Core Audio property listener that ends when it is released.
///
/// `AudioObjectRemovePropertyListenerBlock` does not work from Swift: each call
/// wraps the closure in a new block, so there is nothing to remove. This uses
/// the C function with a token as context. The token is looked up, which makes
/// late calls harmless.
///
/// An action that is already queued may still run after the release.
final class PropertyListener {
    private static let lock = NSLock()
    private static var entries: [UInt: (queue: DispatchQueue, action: () -> Void)] = [:]
    private static var lastToken: UInt = 0

    private let object: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private let token: UInt

    /// Fails when the object does not have the property.
    init?(
        _ object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        queue: DispatchQueue,
        action: @escaping () -> Void
    ) {
        self.object = object
        address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        token = Self.lock.withLock {
            Self.lastToken += 1
            Self.entries[Self.lastToken] = (queue, action)
            return Self.lastToken
        }
        // `deinit` clears the entry after a failure too.
        guard AudioObjectAddPropertyListener(object, &address, Self.call, Self.context(token)) == noErr else {
            return nil
        }
    }

    deinit {
        AudioObjectRemovePropertyListener(object, &address, Self.call, Self.context(token))
        Self.lock.withLock { Self.entries[token] = nil }
    }

    private static func context(_ token: UInt) -> UnsafeMutableRawPointer? {
        UnsafeMutableRawPointer(bitPattern: token)
    }

    private static let call: AudioObjectPropertyListenerProc = { _, _, _, context in
        let token = UInt(bitPattern: context)
        if let entry = lock.withLock({ entries[token] }) {
            entry.queue.async(execute: entry.action)
        }
        return noErr
    }
}
