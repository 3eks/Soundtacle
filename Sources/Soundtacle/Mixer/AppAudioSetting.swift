import Foundation

/// The settings of one app. Only modified ones are stored.
struct AppAudioSetting: Codable, Equatable {
    static let maxVolume = 4.0

    /// Above 1 is boost.
    var volume = 1.0
    var isMuted = false
    var eq = EQSettings()
    var routing = Routing()
    /// From -1 (left) to 1 (right).
    var balance = 0.0

    init() {}

    init(volume: Double, isMuted: Bool = false) {
        self.volume = volume
        self.isMuted = isMuted
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        volume = try values.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        isMuted = try values.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        eq = try values.decodeIfPresent(EQSettings.self, forKey: .eq) ?? EQSettings()
        routing = try values.decodeIfPresent(Routing.self, forKey: .routing) ?? Routing()
        balance = try values.decodeIfPresent(Double.self, forKey: .balance) ?? 0
        sanitize()
    }

    var isModified: Bool {
        isMuted || abs(volume - 1) > 0.001 || !eq.isFlat || !routing.followsSystem || !Balance.isCentered(balance)
    }

    var percent: Int { Int((volume * 100).rounded()) }

    var effectiveGain: Float { isMuted ? 0 : Float(volume) }

    mutating func sanitize() {
        volume = volume.isFinite ? min(max(volume, 0), Self.maxVolume) : 1
        balance = balance.isFinite ? min(max(balance, Balance.range.lowerBound), Balance.range.upperBound) : 0
        eq.sanitize()
        routing.sanitize()
    }
}

// MARK: - Routing

/// Where an app plays.
struct Routing: Codable, Equatable {
    enum Mode: String, Codable {
        case single, multi
    }

    var followsSystem = true
    var mode = Mode.single
    var deviceUIDs: [String] = []

    static func devices(_ uids: [String], mode: Mode) -> Routing {
        var routing = Routing(followsSystem: false, mode: mode, deviceUIDs: uids)
        routing.sanitize()
        return routing
    }

    mutating func sanitize() {
        var seen = Set<String>()
        deviceUIDs = deviceUIDs.filter { !$0.isEmpty && seen.insert($0).inserted }
        if followsSystem || deviceUIDs.isEmpty {
            self = Routing()
        } else if mode == .single {
            deviceUIDs = [deviceUIDs[0]]
        }
    }

    /// The connected devices, or the Mac's output if there are none.
    func outputs(available: Set<String>, systemOutput: String) -> [String] {
        let connected = deviceUIDs.filter(available.contains)
        return connected.isEmpty ? [systemOutput] : connected
    }
}

// MARK: - Balance

/// Turns one side down and never boosts the other.
enum Balance {
    static let range: ClosedRange<Double> = -1...1

    static func leftGain(for balance: Double) -> Double {
        balance > 0 ? max(0, 1 - balance) : 1
    }

    static func rightGain(for balance: Double) -> Double {
        balance < 0 ? max(0, 1 + balance) : 1
    }

    static func isCentered(_ balance: Double) -> Bool {
        abs(balance) < 0.001
    }

    static func label(for balance: Double) -> String {
        if isCentered(balance) { return "Center" }
        let percent = Int((abs(balance) * 100).rounded())
        return balance < 0 ? "Left \(percent)%" : "Right \(percent)%"
    }
}
