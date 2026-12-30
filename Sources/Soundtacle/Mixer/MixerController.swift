import AppKit
import Combine
import CoreAudio
import ServiceManagement

/// State of the interface. The audio itself is handled by `TapEngine`.
@MainActor
final class MixerController: ObservableObject {
    /// Apps that play, plus running apps the user has adjusted.
    @Published private(set) var apps: [AudioApp] = []
    @Published private(set) var settings: [String: AppAudioSetting] = [:]
    @Published private(set) var customPresets: [EQPreset] = []
    @Published private(set) var sliderStep = SliderStep.ten
    @Published private(set) var theme = ThemePreference.soundtacle
    @Published private(set) var showsOutput = true
    @Published var outputDevices: [OutputDeviceInfo] = []
    @Published private(set) var permissionStatus: SystemAudioPermission.Status = .notDetermined
    @Published private(set) var launchAtLogin = false
    /// Name of another per-app mixer that is running.
    @Published private(set) var otherMixer: String?
    @Published private(set) var undoLabel: String?
    @Published var problem: String?
    @Published private var tapError: String?
    @Published private(set) var isPanelOpen = false
    @Published var maxListHeight: CGFloat = 480
    @Published var maxSettingsHeight: CGFloat = 600

    var store: SettingsStore
    let isTest: Bool

    private let engine = TapEngine()
    private var activityMonitor: AudioActivityMonitor?
    private var fallbackTimer: Timer?
    private var permissionTimer: Timer?
    private var refreshWork: DispatchWorkItem?
    private var lastRefresh = Date.distantPast
    /// Processes that started or stopped playing since the last refresh.
    private var changedProcesses: Set<AudioObjectID> = []
    /// The same, for `secondLook`.
    private var announcedProcesses: Set<AudioObjectID> = []
    private var secondLook: DispatchWorkItem?
    private var ticks = 0
    private var saveWork: DispatchWorkItem?
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    /// Results of older plans are ignored.
    private var tapGeneration = 0
    private var undoAction: (() -> Void)?
    /// Apps changed since the panel opened. They keep their tap at 100%, or a
    /// drag across it would restart the sound.
    private var touchedApps: Set<String> = []
    private var undoTimer: Timer?

    var defaultOutput: OutputDeviceInfo? { outputDevices.first(where: \.isDefault) }

    var message: String? {
        if hasAudioAccess, outputDevices.isEmpty { return "No output device is connected." }
        if let problem = problem ?? tapError { return problem }
        return otherMixer.map { "\($0) is running too. Quit one, or both will change the same sound." }
    }

    init(store: SettingsStore = SettingsStore(), isTest: Bool = false) {
        self.store = store
        self.isTest = isTest
        publishStore()
        guard !isTest else { return }

        applyTheme()
        permissionStatus = SystemAudioPermission.status()
        let monitor = AudioActivityMonitor { [weak self] process in
            if let process {
                self?.changedProcesses.insert(process)
                self?.announcedProcesses.insert(process)
            }
            self?.scheduleRefresh()
        } onServiceRestart: { [weak self] in
            self?.engine.forgetAll()
            AudioProcessScanner.reset()
            self?.changedProcesses.removeAll()
            self?.announcedProcesses.removeAll()
            self?.scheduleRefresh()
        }
        monitor.start()
        activityMonitor = monitor

        observe(NSApplication.didBecomeActiveNotification) { [weak self] in self?.refresh(asksEveryProcess: true) }
        observe(NSApplication.willTerminateNotification) { [weak self] in self?.shutdown() }
        observe(NSWorkspace.didWakeNotification, center: NSWorkspace.shared.notificationCenter) { [weak self] in
            self?.refresh(asksEveryProcess: true)
        }
        // Not everything is announced, a changed permission for example.
        // Asking every process is slow, so that happens less often.
        fallbackTimer = repeatingTimer(every: 5) { [weak self] in
            guard let self else { return }
            ticks += 1
            refresh(asksEveryProcess: isPanelOpen || ticks.isMultiple(of: 6))
        }
        refresh(asksEveryProcess: true)
    }

    // MARK: - Reading

    func setting(for app: AudioApp) -> AppAudioSetting {
        settings[app.id] ?? AppAudioSetting()
    }

    func level(for app: AudioApp) -> Double? {
        engine.level(of: app.id).map(Double.init)
    }

    var outputLevel: Double? { apps.compactMap(level).max() }

    // MARK: - Changing an app

    func setVolume(_ volume: Double, for app: AudioApp) {
        change(app) {
            $0.volume = volume
            if volume > 0 { $0.isMuted = false }
        }
    }

    func toggleMute(for app: AudioApp) {
        change(app) { $0.isMuted.toggle() }
    }

    func muteOthers(except kept: AudioApp) {
        for app in apps where app.id != kept.id { change(app) { $0.isMuted = true } }
    }

    func unmuteAllApps() {
        for app in apps { change(app) { $0.isMuted = false } }
    }

    func setBalance(_ balance: Double, for app: AudioApp) {
        change(app) { $0.balance = balance }
    }

    func reset(_ app: AudioApp) {
        rememberForUndo("\(app.name) was reset")
        change(app, keepsUndo: true) { $0 = AppAudioSetting() }
    }

    func resetEverything(updates: UpdateChecker? = nil) {
        let (openedAtLogin, checkedForUpdates) = (launchAtLogin, updates?.isAutomatic == true)
        rememberForUndo("Everything was reset") { [weak self] in
            if openedAtLogin { self?.setLaunchAtLogin(true) }
            if checkedForUpdates { updates?.isAutomatic = true }
        }
        updates?.isAutomatic = false
        store.reset()
        if launchAtLogin { setLaunchAtLogin(false) }
        settingsChanged()
        applyTheme()
        refresh()
    }

    func change(_ app: AudioApp, keepsUndo: Bool = false, _ update: (inout AppAudioSetting) -> Void) {
        // Undo restores all settings, so it ends with the next change.
        if !keepsUndo { clearUndo() }
        touchedApps.insert(app.id)
        store.update(app.id, update)
        settingsChanged()
    }

    // MARK: - Equalizer

    func setGain(_ gain: Double, band: Int, for app: AudioApp) {
        guard EQSettings.frequencies.indices.contains(band) else { return }
        change(app) { $0.eq.gains[band] = gain }
    }

    /// `nil` for a curve made by hand.
    func preset(for app: AudioApp) -> EQPreset? {
        let gains = setting(for: app).eq.gains
        return ([.none] + customPresets + EQPreset.builtIn).first { EQSettings.matches($0.gains, gains) }
    }

    func apply(_ preset: EQPreset, to app: AudioApp) {
        let replacesOwnCurve = self.preset(for: app) == nil
        if replacesOwnCurve { rememberForUndo("Equalizer set to \(preset.name)") }
        change(app, keepsUndo: replacesOwnCurve) { $0.eq = EQSettings(gains: preset.gains) }
    }

    func savePreset(name: String, from app: AudioApp) {
        guard let preset = EQPreset.custom(name: name, gains: setting(for: app).eq.gains) else { return }
        clearUndo()
        store.save(preset)
        storeChanged()
    }

    /// Apps that use the preset keep its curve.
    func remove(_ preset: EQPreset) {
        rememberForUndo("\(preset.name) was deleted")
        store.removePreset(preset.id)
        storeChanged()
    }

    // MARK: - Undo

    /// Call before a change. `more` restores what is not in the store.
    private func rememberForUndo(_ label: String, more: @escaping () -> Void = {}) {
        undoTimer?.invalidate()
        let previous = store
        undoAction = { [weak self] in
            self?.store = previous
            more()
        }
        undoLabel = label
        undoTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearUndo() }
        }
    }

    func undo() {
        guard let undoAction else { return }
        undoAction()
        clearUndo()
        settingsChanged()
        applyTheme()
    }

    private func clearUndo() {
        guard undoAction != nil else { return }
        undoTimer?.invalidate()
        undoTimer = nil
        undoAction = nil
        undoLabel = nil
    }

    // MARK: - General settings

    func setSliderStep(_ step: SliderStep) {
        clearUndo()
        store.sliderStep = step
        storeChanged()
    }

    func setTheme(_ theme: ThemePreference) {
        clearUndo()
        store.theme = theme
        storeChanged()
        applyTheme()
    }

    private func applyTheme() {
        guard !isTest else { return }
        NSApp?.appearance = store.theme.appearance
    }

    func setShowsOutput(_ shown: Bool) {
        clearUndo()
        store.showsOutput = shown
        storeChanged()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = "macOS did not allow the change. See System Settings → General → Login Items."
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: - Permission

    private var hasAudioAccess: Bool { permissionStatus == .authorized }

    func requestPermission() {
        SystemAudioPermission.request { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func setPermission(_ status: SystemAudioPermission.Status) {
        if status != permissionStatus { permissionStatus = status }
        // Without permission a tap would mute its app.
        if !hasAudioAccess { engine.stopAll() }
        // Follow the switch in System Settings without delay.
        if status != .denied {
            permissionTimer?.invalidate()
            permissionTimer = nil
        } else if permissionTimer == nil {
            permissionTimer = repeatingTimer(every: 1) { [weak self] in
                guard SystemAudioPermission.status() != .denied else { return }
                self?.refresh()
            }
        }
    }

    // MARK: - Refresh

    func refresh(asksEveryProcess: Bool = false) {
        guard !isTest else { return }
        lastRefresh = Date()
        let status = SystemAudioPermission.status()
        if status != permissionStatus || status == .denied { setPermission(status) }
        let devices = HAL.outputDevices()
        if devices != outputDevices { outputDevices = devices }
        let mixer = AudioProcessScanner.runningOtherMixer()
        if mixer != otherMixer { otherMixer = mixer }
        let opensAtLogin = SMAppService.mainApp.status == .enabled
        if opensAtLogin != launchAtLogin { launchAtLogin = opensAtLogin }
        store.rememberNames(of: devices.map { ($0.uid, $0.name) })
        updateList(with: AudioProcessScanner.scan(rereading: asksEveryProcess ? nil : changedProcesses))
        changedProcesses.removeAll()
        syncTaps()
    }

    /// Sorts the list. Rows keep their place while the panel is open.
    func panelWillOpen() {
        isPanelOpen = false
        problem = nil
        if isTest { updateList(with: apps) } else { refresh(asksEveryProcess: true) }
        isPanelOpen = true
        syncTaps()
    }

    func panelDidClose() {
        isPanelOpen = false
        touchedApps.removeAll()
        syncTaps()
    }

    func updateList(with running: [AudioApp]) {
        let shown = isPanelOpen ? apps.map(\.id) : []
        let place = Dictionary(uniqueKeysWithValues: shown.enumerated().map { ($1, $0) })
        let list = running
            .filter { $0.isPlaying || store.setting(for: $0.id).isModified || place[$0.id] != nil }
            .sorted { a, b in
                let (first, second) = (place[a.id] ?? .max, place[b.id] ?? .max)
                if first != second { return first < second }
                if a.isPlaying != b.isPlaying { return a.isPlaying }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        if list != apps { apps = list }
    }

    /// Answers the first event of a burst at once and gathers the rest.
    private func scheduleRefresh() {
        refreshWork?.cancel()
        refreshWork = nil
        if Date().timeIntervalSince(lastRefresh) > 0.05 {
            refresh()
        } else {
            refreshWork = after(0.05) { [weak self] in self?.refresh() }
        }

        // A process can answer with its old state right after the event. Ask
        // again, or a muted app could be heard.
        guard !announcedProcesses.isEmpty else { return }
        secondLook?.cancel()
        secondLook = after(0.3) { [weak self] in
            guard let self else { return }
            changedProcesses.formUnion(announcedProcesses)
            announcedProcesses.removeAll()
            refresh()
        }
    }

    // MARK: - Engine

    /// The device an app chose for itself, a call app on a headset for example.
    /// `nil` when it plays on the Mac's output.
    func ownOutput(of app: AudioApp) -> OutputDeviceInfo? {
        guard app.outputDeviceIDs.count == 1,
              let device = outputDevices.first(where: { $0.deviceID == app.outputDeviceIDs[0] }),
              !device.isDefault else { return nil }
        return device
    }

    /// Apps with a changed setting get a tap that replaces their sound. While
    /// the panel is open, the others get one that only measures the level.
    private func syncTaps() {
        guard !isTest else { return }
        tapGeneration += 1
        let generation = tapGeneration
        guard hasAudioAccess, let output = defaultOutput?.uid else {
            engine.apply(TapEngine.Plan())
            tapError = nil
            return
        }
        let rates = Dictionary(outputDevices.map { ($0.uid, $0.sampleRate) }, uniquingKeysWith: { first, _ in first })
        var plan = TapEngine.Plan()
        for app in apps where !app.processObjectIDs.isEmpty {
            let setting = store.setting(for: app.id)
            let listensOnly = !setting.isModified && !touchedApps.contains(app.id)
            if listensOnly, !(isPanelOpen && app.isPlaying) { continue }
            let outputs = setting.routing.outputs(available: Set(rates.keys), systemOutput: ownOutput(of: app)?.uid ?? output)
            plan.requests[app.id] = TapEngine.Request(
                processObjectIDs: app.processObjectIDs,
                listensOnly: listensOnly,
                gain: setting.effectiveGain * setting.eq.levelCompensation,
                eqEnabled: !setting.eq.isFlat,
                eqGains: setting.eq.gains,
                balance: setting.balance,
                outputDeviceUIDs: outputs,
                outputSampleRates: outputs.map { rates[$0] ?? 0 },
                isPlaying: app.isPlaying
            )
        }
        engine.apply(plan) { [weak self] errors in
            guard let self, generation == tapGeneration else { return }
            let failed = errors.keys.filter { plan.requests[$0]?.listensOnly == false }.min()
            let name = apps.first { $0.id == failed }?.name ?? failed
            let text = name.map { "Could not change \($0). It plays as usual." }
            if text != tapError { tapError = text }
        }
    }

    // MARK: - Publishing and saving

    func settingsChanged() {
        storeChanged()
        syncTaps()
    }

    /// Publishes at once and saves half a second later.
    func storeChanged() {
        publishStore()
        guard !isTest else { return }
        saveWork?.cancel()
        saveWork = after(0.5) { [weak self] in self?.store.persist() }
    }

    private func publishStore() {
        if settings != store.settings { settings = store.settings }
        if customPresets != store.customPresets { customPresets = store.customPresets }
        if sliderStep != store.sliderStep { sliderStep = store.sliderStep }
        if theme != store.theme { theme = store.theme }
        if showsOutput != store.showsOutput { showsOutput = store.showsOutput }
    }

    private func shutdown() {
        saveWork?.cancel()
        store.persist()
        activityMonitor?.stop()
        fallbackTimer?.invalidate()
        permissionTimer?.invalidate()
        engine.stopAll()
    }

    // MARK: - Helpers

    private func after(_ seconds: Double, _ action: @escaping @MainActor () -> Void) -> DispatchWorkItem {
        let work = DispatchWorkItem { MainActor.assumeIsolated { action() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        return work
    }

    private func repeatingTimer(every seconds: Double, _ action: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: seconds, repeats: true) { _ in MainActor.assumeIsolated { action() } }
        timer.tolerance = seconds / 5
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    /// Runs the action directly. A task would be too late when the app quits.
    private func observe(
        _ name: Notification.Name,
        center: NotificationCenter = .default,
        _ action: @escaping @MainActor () -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { action() }
        }
        observers.append((center, token))
    }

    #if DEBUG
    /// Fixed state for tests, without audio.
    static func forTests(
        status: SystemAudioPermission.Status = .authorized,
        apps: [AudioApp] = [],
        devices: [OutputDeviceInfo] = [],
        settings: [String: AppAudioSetting] = [:]
    ) -> MixerController {
        let suite = "app.soundtacle.tests"
        let scratch = UserDefaults(suiteName: suite)!
        scratch.removePersistentDomain(forName: suite)
        var store = SettingsStore(defaults: scratch)
        store.replaceSettings(settings)
        store.rememberNames(of: devices.map { ($0.uid, $0.name) })
        let controller = MixerController(store: store, isTest: true)
        controller.permissionStatus = status
        controller.outputDevices = devices
        controller.updateList(with: apps)
        return controller
    }
    #endif
}
