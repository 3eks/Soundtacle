import Foundation

/// Gains of the ten bands in dB.
struct EQSettings: Codable, Equatable {
    static let frequencies: [Double] = [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
    static let bandCount = frequencies.count
    static let gainRange: ClosedRange<Double> = -12...12
    static let flatGains = [Double](repeating: 0, count: bandCount)

    var gains = EQSettings.flatGains

    init(gains: [Double] = EQSettings.flatGains) {
        self.gains = gains
        sanitize()
    }

    var isFlat: Bool { Self.matches(gains, Self.flatGains) }

    /// Factor that takes back the loudness the curve adds. Averages over
    /// octaves, like the energy of music.
    var levelCompensation: Float {
        guard !isFlat else { return 1 }
        let points = (0..<40).map { 24 * pow(21_000 / 24, Double($0) / 39) }
        let response = EQCurve(gains: gains, sampleRate: 48_000).responseDB(at: points, sampleRate: 48_000)
        let power = response.reduce(0) { $0 + pow(10, $1 / 10) } / Double(points.count)
        return Float(1 / max(power, 1).squareRoot())
    }

    mutating func sanitize() {
        let padded = gains.prefix(Self.bandCount) + Self.flatGains.dropFirst(gains.count)
        gains = padded.map { $0.isFinite ? min(max($0, Self.gainRange.lowerBound), Self.gainRange.upperBound) : 0 }
    }

    static func matches(_ a: [Double], _ b: [Double]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.05 }
    }
}

struct EQPreset: Identifiable, Equatable, Codable {
    let id: String
    let name: String
    let gains: [Double]

    static let none = EQPreset(id: "none", name: "None", gains: EQSettings.flatGains)

    struct Group: Identifiable {
        let name: String
        let presets: [EQPreset]
        var id: String { name }
    }

    /// Fitted to the response of the whole filter, because neighboring bands add up.
    static let groups: [Group] = [
        Group(name: "Music", presets: [
            EQPreset(id: "acoustic", name: "Acoustic", gains: [0, 1, 1, 1, 0, 0, 0.5, 1.5, 2, 2]),
            EQPreset(id: "classical", name: "Classical", gains: [0, 0.5, 0.5, 0, 0, 0, 0, 0.5, 1.5, 2.5]),
            EQPreset(id: "electronic", name: "Electronic", gains: [4, 3.5, 2, 0, -1.5, -1, 0.5, 1.5, 2.5, 3.5]),
            EQPreset(id: "hip-hop", name: "Hip-Hop", gains: [4, 4, 2, 0, -1, -0.5, 0.5, 1, 1.5, 2]),
            EQPreset(id: "jazz", name: "Jazz", gains: [1.5, 1.5, 0.5, 0.5, -1, -1, 0, 0.5, 1.5, 2.5]),
            EQPreset(id: "pop", name: "Pop", gains: [1, 1.5, 1, 0, -0.5, 0.5, 1, 2, 2, 2]),
            EQPreset(id: "rock", name: "Rock", gains: [3, 2.5, 1.5, 0, -1.5, -0.5, 1, 2, 2.5, 2.5])
        ]),
        Group(name: "Voice", presets: [
            EQPreset(id: "podcast", name: "Podcast", gains: [-8, -4.5, 0, -1, 0, 1, 2.5, 2.5, 0, -1]),
            EQPreset(id: "calls", name: "Calls", gains: [-9.5, -6.5, -2, -0.5, 0.5, 1.5, 3, 2.5, -1, -5])
        ]),
        Group(name: "Screen", presets: [
            EQPreset(id: "movies", name: "Movies", gains: [3.5, 2.5, 1, -1, 0, 1.5, 2, 1.5, 0.5, 1.5]),
            // Steps and direction.
            EQPreset(id: "games", name: "Games", gains: [-2.5, -1.5, -1, -0.5, 0, 0.5, 2, 3.5, 2.5, 1])
        ]),
        Group(name: "Listening", presets: [
            // Bass is what passes through walls.
            EQPreset(id: "late-night", name: "Late Night", gains: [-8, -5, -2.5, -0.5, 1, 1.5, 1.5, 1, -1, -3]),
            // Equal-loudness contours: quiet sound loses bass and treble.
            EQPreset(id: "low-volume", name: "Low Volume", gains: [6, 4, 2.5, 1, 0, 0, -0.5, 0, 2, 4]),
            // Drops the bass small speakers cannot play and lifts the bass they can.
            EQPreset(id: "laptop-speakers", name: "Laptop Speakers", gains: [-9.5, -3, 3.5, 2.5, 0.5, -0.5, 0.5, 1, 2, 1])
        ]),
        Group(name: "Tone", presets: [
            EQPreset(id: "bass-boost", name: "Bass Boost", gains: [5, 4.5, 3, 1, -0.5, 0, 0, 0, 0, 0]),
            EQPreset(id: "bass-cut", name: "Bass Cut", gains: [-5, -4.5, -3, -1, 0.5, 0, 0, 0, 0, 0]),
            EQPreset(id: "treble-boost", name: "Treble Boost", gains: [0, 0, 0, 0, 0, 0, 1.5, 3, 4.5, 5.5]),
            EQPreset(id: "treble-cut", name: "Treble Cut", gains: [0, 0, 0, 0, 0, 0, -1.5, -3, -4.5, -5.5])
        ])
    ]

    static let builtIn = groups.flatMap(\.presets)

    static func custom(name: String, gains: [Double]) -> EQPreset? {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))
        guard !trimmed.isEmpty else { return nil }
        return EQPreset(id: "custom-" + UUID().uuidString, name: trimmed, gains: EQSettings(gains: gains).gains)
    }
}
