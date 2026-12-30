import Foundation

extension MixerController {
    // MARK: - The Mac's output

    func setOutputVolume(_ volume: Double, for device: OutputDeviceInfo) {
        guard isTest || HAL.setOutputVolume(device.deviceID, volume) else {
            problem = "\(device.name) does not let the Mac change its volume."
            return
        }
        updateDevice(device.uid) { $0.volume = volume }
        if volume > 0, device.isMuted { toggleMute(of: device) }
    }

    func toggleMute(of device: OutputDeviceInfo) {
        guard isTest || HAL.setOutputMute(device.deviceID, !device.isMuted) else {
            problem = "\(device.name) cannot be muted."
            return
        }
        updateDevice(device.uid) { $0.isMuted.toggle() }
    }

    func setDefaultOutput(_ device: OutputDeviceInfo) {
        guard !device.isDefault else { return }
        if isTest {
            for index in outputDevices.indices {
                outputDevices[index].isDefault = outputDevices[index].uid == device.uid
            }
        } else if HAL.setDefaultOutputDevice(device.deviceID) {
            refresh()
        } else {
            problem = "macOS could not switch to \(device.name)."
        }
    }

    var allOutputsMuted: Bool {
        let devices = outputDevices.filter(\.supportsMute)
        return !devices.isEmpty && devices.allSatisfy(\.isMuted)
    }

    func toggleMuteAllOutputs() {
        let mute = !allOutputsMuted
        for device in outputDevices where device.supportsMute && device.isMuted != mute { toggleMute(of: device) }
    }

    private func updateDevice(_ uid: String, _ change: (inout OutputDeviceInfo) -> Void) {
        guard let index = outputDevices.firstIndex(where: { $0.uid == uid }) else { return }
        change(&outputDevices[index])
    }

    // MARK: - The output of one app

    func setRoutingMode(_ mode: Routing.Mode, for app: AudioApp) {
        let routing = setting(for: app).routing
        guard routing.mode != mode else { return }
        switch mode {
        case .multi:
            let start = routing.followsSystem ? [defaultOutput?.uid].compactMap { $0 } : routing.deviceUIDs
            setRouting(.devices(start, mode: .multi), for: app)
        case .single:
            let first = Array(routing.deviceUIDs.prefix(1))
            setRouting(first == [defaultOutput?.uid] ? Routing() : .devices(first, mode: .single), for: app)
        }
    }

    func useSystemOutput(for app: AudioApp) {
        setRouting(Routing(), for: app)
    }

    /// Chooses the device, or toggles it in multi mode. The last one stays on.
    func select(_ uid: String, for app: AudioApp) {
        let routing = setting(for: app).routing
        guard routing.mode == .multi else {
            setRouting(.devices([uid], mode: .single), for: app)
            return
        }
        var uids = routing.deviceUIDs
        if let index = uids.firstIndex(of: uid) {
            guard uids.count > 1 else { return }
            uids.remove(at: index)
        } else {
            uids.append(uid)
        }
        setRouting(.devices(uids, mode: .multi), for: app)
    }

    private func setRouting(_ routing: Routing, for app: AudioApp) {
        change(app) { $0.routing = routing }
        store.rememberNames(of: outputDevices.map { ($0.uid, $0.name) })
        storeChanged()
    }

    func missingDevices(for app: AudioApp) -> [(uid: String, name: String)] {
        let connected = Set(outputDevices.map(\.uid))
        return setting(for: app).routing.deviceUIDs
            .filter { !connected.contains($0) }
            .map { ($0, store.deviceNames[$0] ?? "Unknown Device") }
    }

    /// Text of the tag in the app list. `nil` for the Mac's output.
    func outputSummary(for app: AudioApp) -> String? {
        let routing = setting(for: app).routing
        guard !routing.followsSystem else { return nil }
        let connected = outputDevices.filter { routing.deviceUIDs.contains($0.uid) }
        if let missing = missingDevices(for: app).first, connected.isEmpty { return "\(missing.name) not connected" }
        return connected.count == 1 ? connected[0].name : "\(connected.count) outputs"
    }
}
