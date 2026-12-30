import CoreAudio
import XCTest
@testable import Soundtacle

@MainActor
final class MixerControllerTests: XCTestCase {
    private let music = AudioApp.test("music")
    private let devices = [OutputDeviceInfo.test("mac", isDefault: true), .test("a"), .test("b")]

    func testAnAppThatChoseItsOwnDeviceStaysThere() {
        func device(_ id: AudioObjectID, isDefault: Bool = false) -> OutputDeviceInfo {
            OutputDeviceInfo(uid: "d\(id)", name: "D\(id)", deviceID: id, isDefault: isDefault, volume: 0.5, isMuted: false)
        }
        let mixer = MixerController.forTests(apps: [music], devices: [device(1, isDefault: true), device(2), device(3)])
        var call = music
        XCTAssertNil(mixer.ownOutput(of: call), "Nothing is known yet")
        call.outputDeviceIDs = [2]
        XCTAssertEqual(mixer.ownOutput(of: call)?.uid, "d2")
        call.outputDeviceIDs = [1]
        XCTAssertNil(mixer.ownOutput(of: call), "The Mac's output is not a choice of the app")
        call.outputDeviceIDs = [2, 3]
        XCTAssertNil(mixer.ownOutput(of: call), "Several devices give no clear answer")
        call.outputDeviceIDs = [9]
        XCTAssertNil(mixer.ownOutput(of: call), "An unknown device falls back to the Mac's output")
    }

    func testADeletedPresetCanBeBroughtBack() {
        let mixer = MixerController.forTests(apps: [music])
        mixer.setGain(4, band: 2, for: music)
        mixer.savePreset(name: "Mine", from: music)
        let preset = mixer.customPresets[0]
        mixer.remove(preset)
        XCTAssertTrue(mixer.customPresets.isEmpty)
        XCTAssertEqual(mixer.undoLabel, "Mine was deleted")
        mixer.undo()
        XCTAssertEqual(mixer.customPresets.map(\.name), ["Mine"])
    }

    func testAResetRestoresEveryDefaultAndCanBeUndone() {
        let mixer = MixerController.forTests(apps: [music], settings: ["music": AppAudioSetting(volume: 0.4)])
        mixer.setTheme(.light)
        mixer.setSliderStep(.twenty)
        mixer.setShowsOutput(false)
        mixer.savePreset(name: "Mine", from: music)
        mixer.resetEverything()
        XCTAssertEqual(mixer.setting(for: music).volume, 1)
        XCTAssertEqual(mixer.theme, .soundtacle)
        XCTAssertEqual(mixer.sliderStep, .ten)
        XCTAssertTrue(mixer.showsOutput)
        XCTAssertTrue(mixer.customPresets.isEmpty)
        mixer.undo()
        XCTAssertEqual(mixer.theme, .light)
        XCTAssertEqual(mixer.customPresets.count, 1)
        XCTAssertEqual(mixer.setting(for: music).volume, 0.4)
        XCTAssertNil(mixer.undoLabel)

        mixer.resetEverything()
        mixer.setVolume(0.2, for: music)
        XCTAssertNil(mixer.undoLabel, "Undo must not throw away the newer change")
    }

    // MARK: - Output

    func testOneAndSeveralOutputs() {
        let mixer = MixerController.forTests(apps: [music], devices: devices)
        mixer.setRoutingMode(.multi, for: music)
        XCTAssertEqual(mixer.setting(for: music).routing.deviceUIDs, ["mac"], "Starts with the output in use")
        mixer.select("a", for: music)
        XCTAssertEqual(mixer.setting(for: music).routing.deviceUIDs, ["mac", "a"])
        XCTAssertEqual(mixer.outputSummary(for: music), "2 outputs")
        mixer.select("mac", for: music)
        mixer.select("a", for: music)
        XCTAssertEqual(mixer.setting(for: music).routing.deviceUIDs, ["a"], "The last output stays selected")
        mixer.setRoutingMode(.single, for: music)
        XCTAssertEqual(mixer.setting(for: music).routing, .devices(["a"], mode: .single))
        mixer.select("b", for: music)
        XCTAssertEqual(mixer.setting(for: music).routing.deviceUIDs, ["b"])
        mixer.useSystemOutput(for: music)
        XCTAssertFalse(mixer.setting(for: music).isModified)
    }

    func testSwitchingToSeveralAndBackChangesNothing() {
        let mixer = MixerController.forTests(apps: [music], devices: devices)
        mixer.setRoutingMode(.multi, for: music)
        mixer.setRoutingMode(.single, for: music)
        XCTAssertTrue(mixer.setting(for: music).routing.followsSystem)
    }

    func testAnUnpluggedOutputKeepsItsName() {
        let mixer = MixerController.forTests(apps: [music], devices: devices)
        mixer.select("a", for: music)
        mixer.outputDevices.removeAll { $0.uid == "a" }
        XCTAssertEqual(mixer.missingDevices(for: music).map(\.name), ["A"])
        XCTAssertEqual(mixer.outputSummary(for: music), "A not connected")
    }

    func testTheHeadphoneJackIsFoundInEveryLanguage() {
        let jack = OutputDeviceInfo(
            uid: "BuiltInHeadphoneOutputDevice", name: "Écouteurs externes", deviceID: 1,
            isDefault: true, volume: 0.5, isMuted: false, kind: .builtIn
        )
        XCTAssertEqual(jack.symbol, "headphones")
    }

    // MARK: - Equalizer

    func testPresetsAreRecognizedByTheirCurve() {
        let mixer = MixerController.forTests(apps: [music])
        XCTAssertEqual(mixer.preset(for: music), EQPreset.none)
        mixer.apply(EQPreset.builtIn[0], to: music)
        XCTAssertEqual(mixer.preset(for: music), EQPreset.builtIn[0])
        XCTAssertNil(mixer.undoLabel)

        mixer.setGain(5, band: 7, for: music)
        XCTAssertNil(mixer.preset(for: music))
        mixer.apply(.none, to: music)
        XCTAssertNotNil(mixer.undoLabel, "A curve made by hand can be brought back")
        mixer.undo()
        XCTAssertEqual(mixer.setting(for: music).eq.gains[7], 5)

        mixer.savePreset(name: "Mine", from: music)
        XCTAssertEqual(mixer.preset(for: music)?.name, "Mine")
        mixer.remove(mixer.customPresets[0])
        XCTAssertEqual(mixer.setting(for: music).eq.gains[7], 5, "The app keeps the curve")
    }

    // MARK: - List

    func testTheListShowsPlayingAndAdjustedApps() {
        let mixer = MixerController.forTests(
            apps: [.test("b"), .test("idle", playing: false), .test("a"), .test("adjusted", playing: false)],
            settings: ["adjusted": AppAudioSetting(volume: 0.5)]
        )
        XCTAssertEqual(mixer.apps.map(\.id), ["a", "b", "adjusted"])
    }

    func testRowsKeepTheirPlaceWhileThePanelIsOpen() {
        let mixer = MixerController.forTests(apps: [.test("b"), .test("c")])
        mixer.panelWillOpen()
        mixer.updateList(with: [.test("a"), .test("b", playing: false), .test("c")])
        XCTAssertEqual(mixer.apps.map(\.id), ["b", "c", "a"])
        mixer.panelDidClose()
        mixer.updateList(with: [.test("a"), .test("b", playing: false), .test("c")])
        XCTAssertEqual(mixer.apps.map(\.id), ["a", "c"])
    }

    func testRaisingTheVolumeUnmutes() {
        let mixer = MixerController.forTests(apps: [music])
        mixer.toggleMute(for: music)
        XCTAssertEqual(mixer.setting(for: music).effectiveGain, 0)
        mixer.setVolume(0.5, for: music)
        XCTAssertFalse(mixer.setting(for: music).isMuted)
    }
}
