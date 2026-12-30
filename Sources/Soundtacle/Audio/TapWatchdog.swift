import Foundation

/// Finds taps whose callback has stopped although the app plays. Waits longer
/// after each restart.
struct TapWatchdog {
    static let patience = 4.0
    private static let longestWait = 60.0

    private var lastHeartbeat: UInt64 = 0
    private var stalledFor = 0.0
    private var wait = TapWatchdog.patience

    /// Returns true when the tap should be rebuilt.
    mutating func check(heartbeat: UInt64, isPlaying: Bool, elapsed: Double) -> Bool {
        if heartbeat != lastHeartbeat {
            lastHeartbeat = heartbeat
            stalledFor = 0
            wait = Self.patience
            return false
        }
        guard isPlaying else {
            stalledFor = 0
            return false
        }
        stalledFor += elapsed
        guard stalledFor >= wait else { return false }
        stalledFor = 0
        wait = min(wait * 2, Self.longestWait)
        return true
    }

    mutating func tapRestarted() {
        lastHeartbeat = 0
        stalledFor = 0
    }
}
