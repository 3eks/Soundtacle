import Foundation

/// The user's settings. Nothing is written before `persist()`.
struct SettingsStore {
    enum Key {
        static let settings = "appSettings"
        static let presets = "customPresets"
        static let step = "sliderStep"
        static let deviceNames = "deviceNames"
        static let theme = "theme"
        static let showsOutput = "showsOutput"
    }

    private let defaults: UserDefaults
    private(set) var settings: [String: AppAudioSetting] = [:]
    private(set) var customPresets: [EQPreset] = []
    /// Names of chosen devices, for when they are unplugged.
    private(set) var deviceNames: [String: String] = [:]
    var theme = ThemePreference.soundtacle
    var showsOutput = true
    var sliderStep = SliderStep.ten

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = decode([String: Lossy<AppAudioSetting>].self, Key.settings) ?? [:]
        settings = saved.compactMapValues(\.value).filter(\.value.isModified)
        customPresets = (decode([Lossy<EQPreset>].self, Key.presets) ?? [])
            .compactMap(\.value)
            .filter { $0.gains.count == EQSettings.bandCount }
        deviceNames = defaults.dictionary(forKey: Key.deviceNames) as? [String: String] ?? [:]
        theme = ThemePreference(rawValue: defaults.string(forKey: Key.theme) ?? "") ?? .soundtacle
        showsOutput = defaults.object(forKey: Key.showsOutput) as? Bool ?? true
        sliderStep = SliderStep(rawValue: defaults.integer(forKey: Key.step)) ?? .ten
    }

    private func decode<Value: Decodable>(_ type: Value.Type, _ key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    func persist() {
        encode(settings, Key.settings)
        encode(customPresets, Key.presets)
        defaults.set(deviceNames, forKey: Key.deviceNames)
        defaults.set(theme.rawValue, forKey: Key.theme)
        defaults.set(showsOutput, forKey: Key.showsOutput)
        defaults.set(sliderStep.rawValue, forKey: Key.step)
    }

    private func encode<Value: Encodable>(_ value: Value, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    mutating func reset() {
        settings = [:]
        customPresets = []
        theme = .soundtacle
        showsOutput = true
        sliderStep = .ten
    }

    // MARK: - Apps

    func setting(for key: String) -> AppAudioSetting {
        settings[key] ?? AppAudioSetting()
    }

    mutating func update(_ key: String, _ change: (inout AppAudioSetting) -> Void) {
        var value = setting(for: key)
        change(&value)
        value.sanitize()
        settings[key] = value.isModified ? value : nil
    }

    mutating func replaceSettings(_ new: [String: AppAudioSetting]) {
        settings = new.filter(\.value.isModified)
    }

    mutating func rememberNames(of devices: [(uid: String, name: String)]) {
        let used = Set(settings.values.flatMap(\.routing.deviceUIDs))
        deviceNames = deviceNames.filter { used.contains($0.key) }
        for device in devices where used.contains(device.uid) { deviceNames[device.uid] = device.name }
    }

    // MARK: - Equalizer presets

    /// A preset with the same name is replaced.
    mutating func save(_ preset: EQPreset) {
        customPresets.removeAll { $0.name.localizedCaseInsensitiveCompare(preset.name) == .orderedSame }
        customPresets.append(preset)
        customPresets.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    mutating func removePreset(_ id: String) {
        customPresets.removeAll { $0.id == id }
    }
}

enum ThemePreference: String, CaseIterable, Identifiable {
    case soundtacle, system, light, dark

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// Wrapper for collections: a damaged entry becomes `nil`.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}
