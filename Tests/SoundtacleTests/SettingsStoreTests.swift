import XCTest
@testable import Soundtacle

final class SettingsStoreTests: XCTestCase {
    func testChangesReachTheDiskOnlyWithPersist() {
        let defaults = makeDefaults()
        var store = SettingsStore(defaults: defaults)
        store.update("app") { $0.volume = 0.4 }
        XCTAssertTrue(SettingsStore(defaults: defaults).settings.isEmpty)
        store.persist()
        XCTAssertEqual(SettingsStore(defaults: defaults).setting(for: "app").volume, 0.4)
    }

    func testAnAppBackAtItsDefaultsIsForgotten() {
        var store = SettingsStore(defaults: makeDefaults())
        store.update("app") { $0.volume = 0.5 }
        store.update("app") { $0.volume = 1 }
        XCTAssertTrue(store.settings.isEmpty)
    }

    func testEveryChangeCountsAsModified() {
        XCTAssertFalse(AppAudioSetting().isModified)
        XCTAssertTrue(AppAudioSetting(volume: 1, isMuted: true).isModified)
        var setting = AppAudioSetting()
        setting.balance = 0.1
        XCTAssertTrue(setting.isModified)
        setting = AppAudioSetting()
        setting.eq.gains[3] = 1
        XCTAssertTrue(setting.isModified)
        setting = AppAudioSetting()
        setting.routing = .devices(["a"], mode: .single)
        XCTAssertTrue(setting.isModified)
    }

    func testValuesOutOfRangeAreCorrected() {
        var setting = AppAudioSetting(volume: 9)
        setting.balance = -3
        setting.eq.gains = [20, -30, .nan]
        setting.sanitize()
        XCTAssertEqual(setting.volume, 4)
        XCTAssertEqual(setting.balance, -1)
        XCTAssertEqual(setting.eq.gains, [12, -12, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(AppAudioSetting(volume: 0.3, isMuted: true).effectiveGain, 0)
    }

    func testOneDamagedEntryDoesNotLoseTheOthers() {
        let defaults = makeDefaults()
        defaults.set(Data(#"{"good":{"volume":0.5},"bad":{"volume":"loud"}}"#.utf8), forKey: SettingsStore.Key.settings)
        XCTAssertEqual(SettingsStore(defaults: defaults).settings.keys.sorted(), ["good"])
        defaults.set(Data("nonsense".utf8), forKey: SettingsStore.Key.settings)
        XCTAssertTrue(SettingsStore(defaults: defaults).settings.isEmpty)
    }

    func testPresetsAndOptionsSurviveARestart() throws {
        let defaults = makeDefaults()
        var store = SettingsStore(defaults: defaults)
        store.sliderStep = .twenty
        store.theme = .dark
        store.showsOutput = false
        store.save(try XCTUnwrap(EQPreset.custom(name: "Desk", gains: [Double](repeating: 1, count: 10))))
        store.persist()
        let loaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(loaded.sliderStep, .twenty)
        XCTAssertEqual(loaded.theme, .dark)
        XCTAssertFalse(loaded.showsOutput)
        XCTAssertEqual(loaded.customPresets.map(\.name), ["Desk"])
    }

    func testAPresetWithTheSameNameIsReplaced() throws {
        var store = SettingsStore(defaults: makeDefaults())
        store.save(try XCTUnwrap(EQPreset.custom(name: "Desk", gains: [1])))
        store.save(try XCTUnwrap(EQPreset.custom(name: " desk ", gains: [40])))
        XCTAssertEqual(store.customPresets.count, 1)
        XCTAssertEqual(store.customPresets[0].gains[0], 12)
        XCTAssertNil(EQPreset.custom(name: "  ", gains: [1]))
    }

    func testRoutingIsCleanedUp() {
        XCTAssertEqual(Routing.devices(["a", "b", "a", ""], mode: .multi).deviceUIDs, ["a", "b"])
        XCTAssertEqual(Routing.devices(["a", "b"], mode: .single).deviceUIDs, ["a"])
        XCTAssertEqual(Routing.devices([], mode: .multi), Routing())
    }

    func testRoutingFallsBackWhenADeviceIsGone() {
        let both = Routing.devices(["a", "b"], mode: .multi)
        XCTAssertEqual(both.outputs(available: ["a", "b", "mac"], systemOutput: "mac"), ["a", "b"])
        XCTAssertEqual(both.outputs(available: ["b", "mac"], systemOutput: "mac"), ["b"])
        XCTAssertEqual(both.outputs(available: ["mac"], systemOutput: "mac"), ["mac"])
        XCTAssertEqual(Routing().outputs(available: ["a"], systemOutput: "mac"), ["mac"])
    }

    func testBuiltInPresetsAreValid() {
        XCTAssertEqual(EQPreset.none.name, "None")
        XCTAssertEqual(Set(EQPreset.builtIn.map(\.id)).count, EQPreset.builtIn.count)
        for preset in EQPreset.builtIn {
            XCTAssertEqual(EQSettings(gains: preset.gains).gains, preset.gains, preset.name)
            XCTAssertFalse(EQSettings(gains: preset.gains).isFlat, preset.name)
        }
    }

    func testPresetsKeepTheVolumeAndLeaveRoomForPeaks() {
        XCTAssertEqual(EQSettings().levelCompensation, 1)
        let frequencies = EQSettings.frequencies
        for preset in EQPreset.builtIn {
            let factor = EQSettings(gains: preset.gains).levelCompensation
            XCTAssertLessThanOrEqual(factor, 1, preset.name)
            let peak = EQCurve(gains: preset.gains, sampleRate: 48_000).responseDB(at: frequencies, sampleRate: 48_000).max()!
            XCTAssertLessThan(peak + 20 * log10(Double(factor)), 4.5, preset.name)
        }
    }

    func testBalanceOnlyTurnsDown() {
        XCTAssertEqual([Balance.leftGain(for: 1), Balance.rightGain(for: 1)], [0, 1])
        XCTAssertEqual([Balance.leftGain(for: -0.5), Balance.rightGain(for: -0.5)], [1, 0.5])
        XCTAssertEqual([0, -0.3, 0.55].map(Balance.label), ["Center", "Left 30%", "Right 55%"])
    }
}
