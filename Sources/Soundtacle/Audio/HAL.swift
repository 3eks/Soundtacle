import AudioToolbox
import CoreAudio
import Foundation

enum AudioSupportError: Error, CustomStringConvertible {
    case osStatus(OSStatus, String)

    var description: String {
        switch self {
        case .osStatus(let status, let step):
            return "\(step) failed (OSStatus \(status))"
        }
    }
}

struct OutputDeviceInfo: Identifiable, Equatable {
    let uid: String
    let name: String
    let deviceID: AudioDeviceID
    var isDefault: Bool
    var volume: Double?
    var isMuted: Bool
    var supportsMute: Bool = true
    /// Changes when a Bluetooth headset switches to call mode.
    var sampleRate: Double = 48_000
    var kind: OutputDeviceKind = .other

    var id: String { uid }
}

enum OutputDeviceKind: Equatable {
    case builtIn, bluetooth, display, airPlay, usb, virtual, aggregate, other

    init(transport: UInt32) {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: self = .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: self = .bluetooth
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: self = .display
        case kAudioDeviceTransportTypeAirPlay: self = .airPlay
        case kAudioDeviceTransportTypeUSB: self = .usb
        case kAudioDeviceTransportTypeVirtual: self = .virtual
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: self = .aggregate
        default: self = .other
        }
    }
}

/// Typed access to Core Audio properties.
enum HAL {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func value<T>(
        _ object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        initial: T
    ) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        var result = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &result) { pointer in
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, pointer)
        }
        return status == noErr ? result : nil
    }

    static func array<T>(
        _ object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        as type: T.Type = T.self
    ) -> [T] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, raw) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<T>.size
        let typed = raw.bindMemory(to: T.self, capacity: count)
        return Array(UnsafeBufferPointer(start: typed, count: count))
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var result: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &result) { pointer in
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, pointer)
        }
        guard status == noErr, let result else { return nil }
        return result as String
    }

    static func defaultOutputDevice() -> AudioDeviceID? {
        guard let device: AudioDeviceID = value(
            system,
            kAudioHardwarePropertyDefaultOutputDevice,
            initial: AudioDeviceID(kAudioObjectUnknown)
        ), device != kAudioObjectUnknown else {
            return nil
        }
        return device
    }

    @discardableResult
    static func setDefaultOutputDevice(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = device
        let status = AudioObjectSetPropertyData(
            system,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &id
        )
        return status == noErr
    }

    static func outputSupportsMute(_ device: AudioDeviceID) -> Bool {
        let elements = controlElements(device, selector: kAudioDevicePropertyMute).filter {
            isSettable(device, kAudioDevicePropertyMute, element: $0)
        }
        return !elements.isEmpty
    }

    // MARK: - Output devices

    static let aggregateUIDPrefix = "app.soundtacle.aggregate."

    static func device(withUID uid: String) -> AudioDeviceID? {
        array(system, kAudioHardwarePropertyDevices, as: AudioDeviceID.self).first {
            string($0, kAudioDevicePropertyDeviceUID) == uid
        }
    }

    /// Replaces a multi-output device from Audio MIDI Setup by its members,
    /// because aggregate devices cannot be nested.
    static func hardwareOutputs(for uids: [String]) -> [String] {
        var result: [String] = []
        for uid in uids {
            var members = [uid]
            if let id = device(withUID: uid),
               let transport: UInt32 = value(id, kAudioDevicePropertyTransportType, initial: 0),
               OutputDeviceKind(transport: transport) == .aggregate {
                let parts = array(id, kAudioAggregateDevicePropertyActiveSubDeviceList, as: AudioObjectID.self)
                    .filter { outputChannelCount($0) > 0 }
                    .compactMap { string($0, kAudioDevicePropertyDeviceUID) }
                if !parts.isEmpty { members = parts }
            }
            for member in members where !result.contains(member) { result.append(member) }
        }
        return result
    }

    /// Zero-based stereo pair. Audio interfaces can use another than the first.
    static func stereoChannels(ofDeviceWithUID uid: String) -> (left: Int, right: Int) {
        guard let id = device(withUID: uid) else { return (0, 1) }
        let pair = array(id, kAudioDevicePropertyPreferredChannelsForStereo, scope: kAudioObjectPropertyScopeOutput, as: UInt32.self)
        guard pair.count == 2, pair[0] > 0, pair[1] > 0, pair[0] != pair[1] else { return (0, 1) }
        return (Int(pair[0]) - 1, Int(pair[1]) - 1)
    }

    /// Zero for anything that is not an output device.
    static func outputChannelCount(_ device: AudioObjectID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else {
            return 0
        }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    /// All output devices, the default first, then alphabetically.
    static func outputDevices() -> [OutputDeviceInfo] {
        let defaultID = defaultOutputDevice()
        var result: [OutputDeviceInfo] = []
        for device in array(system, kAudioHardwarePropertyDevices, as: AudioDeviceID.self) {
            guard outputChannelCount(device) > 0 else { continue }
            guard let uid = string(device, kAudioDevicePropertyDeviceUID), !uid.isEmpty else { continue }
            // The private aggregates of this app are listed too.
            guard !uid.hasPrefix(aggregateUIDPrefix) else { continue }
            let name = string(device, kAudioObjectPropertyName) ?? "Output Device"
            result.append(OutputDeviceInfo(
                uid: uid,
                name: name,
                deviceID: device,
                isDefault: device == defaultID,
                volume: outputVolume(of: device),
                isMuted: outputMute(of: device) ?? false,
                supportsMute: outputSupportsMute(device),
                sampleRate: value(device, kAudioDevicePropertyNominalSampleRate, initial: Float64(0)) ?? 48_000,
                kind: OutputDeviceKind(transport: value(device, kAudioDevicePropertyTransportType, initial: UInt32(0)) ?? 0)
            ))
        }
        return result.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - Output volume and mute

    private static func hasProperty(
        _ device: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement
    ) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: element
        )
        return AudioObjectHasProperty(device, &address)
    }

    private static func isSettable(
        _ device: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement
    ) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: element
        )
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr else { return false }
        return settable.boolValue
    }

    /// The main element, or the channels of a device without one.
    private static func controlElements(_ device: AudioObjectID, selector: AudioObjectPropertySelector) -> [AudioObjectPropertyElement] {
        if hasProperty(device, selector, element: kAudioObjectPropertyElementMain) {
            return [kAudioObjectPropertyElementMain]
        }
        let channels = min(outputChannelCount(device), 8)
        guard channels > 0 else { return [] }
        return (1...channels).map { AudioObjectPropertyElement($0) }.filter { hasProperty(device, selector, element: $0) }
    }

    private static func readFloat(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement) -> Float? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: element
        )
        var result: Float = 0
        var size = UInt32(MemoryLayout<Float>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &result) == noErr else { return nil }
        return result
    }

    private static func writeFloat(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement, value: Float) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: element
        )
        var v = value
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float>.size), &v) == noErr
    }

    /// Main volume of a device with one control per channel. Keeps its balance.
    private static let virtualVolume = kAudioHardwareServiceDeviceProperty_VirtualMainVolume

    private static func hasOwnMainVolume(_ device: AudioObjectID) -> Bool {
        hasProperty(device, kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain)
    }

    static func outputVolume(of device: AudioObjectID) -> Double? {
        if !hasOwnMainVolume(device),
           let volume = readFloat(device, virtualVolume, element: kAudioObjectPropertyElementMain) {
            return Double(volume)
        }
        let elements = controlElements(device, selector: kAudioDevicePropertyVolumeScalar)
        guard !elements.isEmpty else { return nil }
        let values = elements.compactMap { readFloat(device, kAudioDevicePropertyVolumeScalar, element: $0) }
        guard !values.isEmpty else { return nil }
        return Double(values.reduce(0, +) / Float(values.count))
    }

    static func outputMute(of device: AudioObjectID) -> Bool? {
        let elements = controlElements(device, selector: kAudioDevicePropertyMute)
        guard !elements.isEmpty else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: elements[0]
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }

    @discardableResult
    static func setOutputVolume(_ device: AudioObjectID, _ volume: Double) -> Bool {
        let v = Float(min(max(volume, 0), 1))
        if !hasOwnMainVolume(device),
           writeFloat(device, virtualVolume, element: kAudioObjectPropertyElementMain, value: v) {
            return true
        }
        let elements = controlElements(device, selector: kAudioDevicePropertyVolumeScalar).filter {
            isSettable(device, kAudioDevicePropertyVolumeScalar, element: $0)
        }
        guard !elements.isEmpty else { return false }
        var ok = false
        for element in elements where writeFloat(device, kAudioDevicePropertyVolumeScalar, element: element, value: v) {
            ok = true
        }
        return ok
    }

    @discardableResult
    static func setOutputMute(_ device: AudioObjectID, _ muted: Bool) -> Bool {
        let elements = controlElements(device, selector: kAudioDevicePropertyMute).filter {
            isSettable(device, kAudioDevicePropertyMute, element: $0)
        }
        guard !elements.isEmpty else { return false }
        var ok = false
        for element in elements {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: element
            )
            var v: UInt32 = muted ? 1 : 0
            if AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v) == noErr {
                ok = true
            }
        }
        return ok
    }
}
