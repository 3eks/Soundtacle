import CoreAudio
import Foundation

/// Listens to processes, devices, volumes and the audio service itself, and
/// reports every change on the main actor.
final class AudioActivityMonitor {
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    /// macOS 27 only announces `IsRunning`, not `IsRunningOutput`. A process
    /// that already records announces neither when it starts to play, but its
    /// devices change.
    private static let processProperties: [(AudioObjectPropertySelector, AudioObjectPropertyScope)] = [
        (kAudioProcessPropertyIsRunning, kAudioObjectPropertyScopeGlobal),
        (kAudioProcessPropertyIsRunningOutput, kAudioObjectPropertyScopeGlobal),
        (kAudioProcessPropertyDevices, kAudioObjectPropertyScopeWildcard)
    ]
    private static let deviceProperties: [(AudioObjectPropertySelector, AudioObjectPropertyScope)] = [
        (kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput),
        (kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput),
        (kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal)
    ]

    private let onChange: @MainActor (_ process: AudioObjectID?) -> Void
    private let onServiceRestart: @MainActor () -> Void
    private var systemListeners: [PropertyListener] = []
    private var processListeners: [AudioObjectID: [PropertyListener]] = [:]
    private var deviceListeners: [AudioObjectID: [PropertyListener]] = [:]
    private var isRunning = false

    /// - Parameter onChange: receives the process that started or stopped
    ///   playing, or `nil` for any other change.
    init(onChange: @escaping @MainActor (_ process: AudioObjectID?) -> Void, onServiceRestart: @escaping @MainActor () -> Void = {}) {
        self.onChange = onChange
        self.onServiceRestart = onServiceRestart
    }

    deinit {
        stop()
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true

        addSystemListener(kAudioHardwarePropertyProcessObjectList)
        addSystemListener(kAudioHardwarePropertyDefaultOutputDevice)
        addSystemListener(kAudioHardwarePropertyDevices)
        addSystemListener(kAudioHardwarePropertyServiceRestarted)
        updateProcessListeners()
        updateDeviceListeners()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        systemListeners.removeAll()
        processListeners.removeAll()
        deviceListeners.removeAll()
    }

    private func listen(
        to objectID: AudioObjectID,
        _ properties: [(AudioObjectPropertySelector, AudioObjectPropertyScope)],
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        isProcess: Bool = false
    ) -> [PropertyListener] {
        properties.compactMap { selector, scope in
            PropertyListener(objectID, selector, scope: scope, element: element, queue: .main) { [weak self] in
                self?.fire(isProcess ? objectID : nil)
            }
        }
    }

    private func fire(_ process: AudioObjectID? = nil) {
        guard isRunning else { return }
        MainActor.assumeIsolated { onChange(process) }
    }

    private func addSystemListener(_ selector: AudioObjectPropertySelector) {
        let listener = PropertyListener(Self.system, selector, queue: .main) { [weak self] in
            guard let self, isRunning else { return }
            switch selector {
            case kAudioHardwarePropertyServiceRestarted:
                // All object IDs are new after a restart of coreaudiod.
                stop()
                MainActor.assumeIsolated { self.onServiceRestart() }
                start()
            case kAudioHardwarePropertyProcessObjectList:
                updateProcessListeners()
                fire()
            case kAudioHardwarePropertyDevices:
                updateDeviceListeners()
                fire()
            default:
                fire()
            }
        }
        if let listener { systemListeners.append(listener) }
    }

    private func updateProcessListeners() {
        guard isRunning else { return }
        let current = Set(HAL.array(Self.system, kAudioHardwarePropertyProcessObjectList, as: AudioObjectID.self))
        processListeners = processListeners.filter { current.contains($0.key) }
        for objectID in current where processListeners[objectID] == nil {
            processListeners[objectID] = listen(to: objectID, Self.processProperties, isProcess: true)
        }
    }

    private func updateDeviceListeners() {
        guard isRunning else { return }
        let current = Set(HAL.outputDevices().map(\.deviceID))
        deviceListeners = deviceListeners.filter { current.contains($0.key) }
        for objectID in current where deviceListeners[objectID] == nil {
            // Some devices have one volume, others one per channel.
            deviceListeners[objectID] = listen(to: objectID, Self.deviceProperties, element: kAudioObjectPropertyElementWildcard)
        }
    }
}
