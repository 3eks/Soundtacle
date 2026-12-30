import Foundation

/// Volume and fader position. The upper half of the fader is boost.
enum VolumeScale {
    /// Position of 100%.
    static let unity = 0.5

    static func position(for volume: Double) -> Double {
        let volume = min(max(volume, 0), AppAudioSetting.maxVolume)
        return volume <= 1
            ? volume * unity
            : unity + (volume - 1) / (AppAudioSetting.maxVolume - 1) * (1 - unity)
    }

    static func volume(at position: Double) -> Double {
        let position = min(max(position, 0), 1)
        return position <= unity
            ? position / unity
            : 1 + (position - unity) / (1 - unity) * (AppAudioSetting.maxVolume - 1)
    }
}

enum SliderStep: Int, CaseIterable, Identifiable {
    case fine = 1, ten = 10, twenty = 20

    var id: Int { rawValue }

    /// Boost has three times the range on the same length.
    private var boostStep: Double {
        switch self {
        case .fine: return 0.05
        case .ten: return 0.25
        case .twenty: return 0.5
        }
    }

    private var step: Double { Double(rawValue) / 100 }

    var equalizerStep: Double {
        switch self {
        case .fine: return 0.5
        case .ten: return 1
        case .twenty: return 2
        }
    }

    func snap(volume: Double) -> Double {
        let snapped = volume <= 1 ? Self.round(volume, to: step) : 1 + Self.round(volume - 1, to: boostStep)
        return min(max(snapped, 0), AppAudioSetting.maxVolume)
    }

    func snap(balance: Double) -> Double {
        min(max(Self.round(balance, to: step), -1), 1)
    }

    func snap(gain: Double) -> Double {
        let range = EQSettings.gainRange
        return min(max(Self.round(gain, to: equalizerStep), range.lowerBound), range.upperBound)
    }

    func next(after volume: Double, up: Bool) -> Double {
        let tolerance = 0.001
        let size = volume > 1 + tolerance || (up && volume > 1 - tolerance) ? boostStep : step
        let base = size == boostStep ? 1.0 : 0.0
        let index = (volume - base) / size
        let target = up ? (index + tolerance).rounded(.down) + 1 : (index - tolerance).rounded(.up) - 1
        let next = Self.round(base + target * size, to: 0.01)
        // Going up always stops at 100%.
        return min(max(up && base == 0 ? min(next, 1) : next, 0), AppAudioSetting.maxVolume)
    }

    private static func round(_ value: Double, to step: Double) -> Double {
        let stop = (value / step).rounded() * step
        // Keeps 0.3 at 0.3 instead of 0.30000000000000004.
        return (stop * 1_000).rounded() / 1_000
    }
}
