import CoreAudio
import Foundation

/// A process tap on one app and the private aggregate device that plays the
/// processed sound.
///
/// A running callback keeps the Mac awake and shows the recording indicator,
/// so the tap is paused while its app is silent.
///
/// Call all methods on `controlQueue`.
final class AppTap {
    private let appKey: String
    private(set) var processObjectIDs: [AudioObjectID]
    private let controlQueue: DispatchQueue
    /// Called on the control queue when the tap has started itself.
    var onWake: () -> Void = {}
    private var wakeListeners: [PropertyListener] = []

    private var core: RenderCore
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private(set) var isRunning = false
    private var tapDescription: CATapDescription?

    init(
        appKey: String,
        processObjectIDs: [AudioObjectID],
        controlQueue: DispatchQueue,
        listensOnly: Bool = false,
        outputDeviceUIDs: [String],
        startsRunning: Bool = true,
        initialGain: Float,
        eqEnabled: Bool,
        eqGains: [Double],
        balance: Double = 0
    ) throws {
        guard !processObjectIDs.isEmpty else {
            throw AudioSupportError.osStatus(OSStatus(paramErr), "Create tap without a process")
        }
        guard let firstOutput = outputDeviceUIDs.first, !firstOutput.isEmpty else {
            throw AudioSupportError.osStatus(OSStatus(paramErr), "Create tap without an output device")
        }
        self.appKey = appKey
        self.processObjectIDs = processObjectIDs
        self.controlQueue = controlQueue
        self.core = RenderCore(sampleRate: 48_000, initialGain: initialGain, eqEnabled: eqEnabled, eqGains: eqGains, balance: balance)
        do {
            let tap = try createTap(listensOnly: listensOnly)
            let devices = HAL.hardwareOutputs(for: outputDeviceUIDs)
            let clock = devices.first ?? firstOutput
            try createAggregate(tap: tap.uuid, devices: devices, clock: clock)
            // The filters need the rate of the device, which is known by now.
            let rate = streamSampleRate(of: aggregateID, selector: kAudioDevicePropertyStreamFormat, scope: kAudioObjectPropertyScopeOutput) ?? tap.rate
            core = RenderCore(
                sampleRate: rate,
                initialGain: initialGain,
                eqEnabled: eqEnabled,
                eqGains: eqGains,
                balance: balance,
                stereoChannels: devices.count == 1 ? HAL.stereoChannels(ofDeviceWithUID: clock) : (0, 1),
                pairsMonoStreams: devices.count == 1
            )
            try createCallback()
            if startsRunning { try setRunning(true) }
            listenForPlayback()
        } catch {
            stop()
            throw error
        }
    }

    func setGain(_ gain: Float) {
        core.setGain(gain)
    }

    func setEQ(enabled: Bool, gains: [Double]) {
        core.setEQ(enabled: enabled, gains: gains)
    }

    func setBalance(_ balance: Double) {
        core.setBalance(balance)
    }

    var meter: SignalMeter { core.meter }

    /// Points the running tap at other processes, for browsers that start and
    /// end helpers. Returns false when macOS refuses and a new tap is needed.
    func updateProcesses(_ ids: [AudioObjectID]) -> Bool {
        guard tapID != kAudioObjectUnknown, let tapDescription else { return false }
        tapDescription.processes = ids
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyDescription,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value = tapDescription
        let status = withUnsafePointer(to: &value) { pointer in
            AudioObjectSetPropertyData(tapID, &address, 0, nil, UInt32(MemoryLayout<CATapDescription>.size), pointer)
        }
        guard status == noErr else { return false }
        processObjectIDs = ids
        listenForPlayback()
        return true
    }

    /// While paused, the app plays as if there were no tap.
    func setRunning(_ running: Bool) throws {
        guard running != isRunning, let procID else { return }
        if running {
            core.restart()
            let status = AudioDeviceStart(aggregateID, procID)
            guard status == noErr else { throw AudioSupportError.osStatus(status, "Start audio") }
        } else {
            AudioDeviceStop(aggregateID, procID)
            core.restart()
        }
        isRunning = running
    }

    // MARK: - Waking up

    /// A paused tap starts itself. Going through the main thread would let the
    /// first sound through unchanged.
    private func listenForPlayback() {
        // See `AudioActivityMonitor.processProperties` for why it takes three.
        let signals = [kAudioProcessPropertyIsRunning, kAudioProcessPropertyIsRunningOutput, kAudioProcessPropertyDevices]
        wakeListeners = processObjectIDs.flatMap { object in
            signals.compactMap { selector in
                PropertyListener(object, selector, scope: kAudioObjectPropertyScopeWildcard, queue: controlQueue) { [weak self] in
                    self?.wakeIfPlaying()
                }
            }
        }
        // It may have started in the meantime.
        wakeIfPlaying()
    }

    var isAppPlaying: Bool {
        processObjectIDs.contains { (HAL.value($0, kAudioProcessPropertyIsRunningOutput, initial: UInt32(0)) ?? 0) != 0 }
    }

    private func wakeIfPlaying() {
        guard !isRunning, tapID != kAudioObjectUnknown else { return }
        guard isAppPlaying, (try? setRunning(true)) != nil else { return }
        onWake()
    }

    /// For a restarted audio service: the old IDs may belong to other objects,
    /// so nothing is destroyed.
    func abandon() {
        wakeListeners.removeAll()
        isRunning = false
        procID = nil
        tapID = AudioObjectID(kAudioObjectUnknown)
        aggregateID = AudioObjectID(kAudioObjectUnknown)
    }

    /// Safe to call more than once and after a failed start.
    func stop() {
        wakeListeners.removeAll()
        if isRunning, let procID {
            AudioDeviceStop(aggregateID, procID)
            isRunning = false
        }
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            procID = nil
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
    }

    // MARK: - Setup

    private func createTap(listensOnly: Bool) throws -> (uuid: UUID, rate: Double) {
        let description = CATapDescription(stereoMixdownOfProcesses: processObjectIDs)
        let uuid = UUID()
        description.uuid = uuid
        description.name = "Soundtacle – \(appKey)"
        description.isPrivate = true
        // The app is muted as soon as the callback reads the tap.
        description.muteBehavior = listensOnly ? .unmuted : .mutedWhenTapped
        tapDescription = description

        let status = AudioHardwareCreateProcessTap(description, &tapID)
        guard status == noErr, tapID != kAudioObjectUnknown else {
            throw AudioSupportError.osStatus(status, "Create audio tap")
        }
        return (uuid, streamSampleRate(of: tapID, selector: kAudioTapPropertyFormat) ?? 48_000)
    }

    private func createAggregate(tap: UUID, devices: [String], clock: String) throws {
        // The first device sets the clock. A Bluetooth output and the tap
        // already share one, and drift compensation on top would crackle.
        let transport: UInt32 = HAL.device(withUID: clock)
            .flatMap { HAL.value($0, kAudioDevicePropertyTransportType, initial: 0) } ?? 0
        let matchesTapClock = OutputDeviceKind(transport: transport) != .bluetooth
        let uid = HAL.aggregateUIDPrefix + UUID().uuidString
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Soundtacle – \(appKey)",
            kAudioAggregateDeviceUIDKey: uid,
            kAudioAggregateDeviceMainSubDeviceKey: clock,
            kAudioAggregateDeviceIsPrivateKey: true,
            // Not stacked, so every device keeps its own streams.
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: devices.map { uid in
                [kAudioSubDeviceUIDKey: uid, kAudioSubDeviceDriftCompensationKey: uid != clock] as [String: Any]
            },
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: tap.uuidString, kAudioSubTapDriftCompensationKey: matchesTapClock] as [String: Any]
            ]
        ]
        let status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID)
        guard status == noErr, aggregateID != kAudioObjectUnknown else {
            throw AudioSupportError.osStatus(status, "Create aggregate device")
        }
    }

    private func createCallback() throws {
        let core = core
        // No queue: the block runs on the audio thread itself.
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) { _, input, _, output, _ in
            core.process(input: input, output: output)
        }
        guard status == noErr, procID != nil else {
            throw AudioSupportError.osStatus(status, "Create audio callback")
        }

        try restrictInputStreamsToTap()
    }

    private func streamSampleRate(
        of object: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> Double? {
        let format = HAL.value(object, selector, scope: scope, initial: AudioStreamBasicDescription())
        return format.flatMap { $0.mSampleRate > 0 ? $0.mSampleRate : nil }
    }

    /// The aggregate device also exposes the microphone of its output device.
    /// Reading that would open the microphone and switch Bluetooth headsets to
    /// call quality, so only the last stream, the tap, stays enabled.
    private func restrictInputStreamsToTap() throws {
        var streamsAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(aggregateID, &streamsAddress, 0, nil, &size) == noErr else { return }
        let streamCount = Int(size) / MemoryLayout<AudioStreamID>.size
        guard streamCount > 0, let procID else { return }

        let prefixSize = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)
            ?? (MemoryLayout<AudioHardwareIOProcStreamUsage>.size - MemoryLayout<UInt32>.size)
        let usageSize = prefixSize + streamCount * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: usageSize,
            alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment
        )
        defer { raw.deallocate() }
        raw.initializeMemory(as: UInt8.self, repeating: 0, count: usageSize)

        raw.storeBytes(of: procID, toByteOffset: 0, as: AudioDeviceIOProcID?.self)
        raw.storeBytes(of: UInt32(streamCount), toByteOffset: MemoryLayout<UnsafeMutableRawPointer?>.size, as: UInt32.self)
        for index in 0..<streamCount {
            raw.storeBytes(
                of: UInt32(index == streamCount - 1 ? 1 : 0),
                toByteOffset: prefixSize + index * MemoryLayout<UInt32>.size,
                as: UInt32.self
            )
        }

        var usageAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyIOProcStreamUsage,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(aggregateID, &usageAddress, 0, nil, UInt32(usageSize), raw)
        if status != noErr, streamCount > 1 {
            throw AudioSupportError.osStatus(status, "Keep the microphone closed")
        }
    }
}
