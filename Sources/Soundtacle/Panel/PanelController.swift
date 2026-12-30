import AppKit
import Combine
import SwiftUI

/// Takes keys without activating the app.
final class PanelWindow: NSPanel {
    /// Space for the shadow beside the glass.
    static let shadowRoom: CGFloat = 36

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: UI.popupWidth, height: 420),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        // The glass has its own shadow.
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        becomesKeyOnlyIfNeeded = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Glass around the content, at the top of a window as tall as the screen. The
/// window keeps its size, because resizing it lags behind an animation.
struct PanelSurface<Content: View>: View {
    @EnvironmentObject private var mixer: MixerController
    let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: UI.panelRadius, style: .continuous)
        content
            .background(mixer.theme.wash)
            .animation(UI.pageAnimation, value: mixer.theme)
            .clipShape(shape)
            .glassEffect(.regular, in: shape)
            .padding(.horizontal, PanelWindow.shadowRoom)
            .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// The menu bar item, its right-click menu and the panel below it.
@MainActor
final class PanelController: NSObject {
    private let mixer: MixerController
    private let updates: UpdateChecker
    private let state: PanelState
    private let panel = PanelWindow()
    private var statusItem: NSStatusItem?
    private var hostingView: NSHostingView<AnyView>?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?
    private var permissionObserver: AnyCancellable?
    private(set) var isShown = false

    private var eventMonitorsInstalled = false
    /// A click on the menu bar icon can count as an outside click. The button
    /// action that follows must not open the panel again.
    private var lastOutsideHide = Date.distantPast

    init(mixer: MixerController, updates: UpdateChecker, state: PanelState) {
        self.state = state
        self.mixer = mixer
        self.updates = updates
        super.init()
    }

    // MARK: - Setup

    func start() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // macOS remembers under this name where the user dragged the icon.
        item.autosaveName = "Soundtacle"
        if let button = item.button {
            button.image = MenuBarMark.image
            button.imagePosition = .imageOnly
            button.toolTip = "Soundtacle"
            button.setAccessibilityLabel("Soundtacle")
            button.target = self
            button.action = #selector(statusItemPressed(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item

        UI.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let root = MixerView()
            .environmentObject(mixer)
            .environmentObject(state)
            .environmentObject(updates)
        let hosting = NSHostingView(rootView: AnyView(PanelSurface(content: root).environmentObject(mixer)))
        hosting.sizingOptions = []
        panel.contentView = hosting
        hostingView = hosting
        placeWindow()

        // The permission dialog closes the panel. Bring it back afterwards.
        var last = mixer.permissionStatus
        permissionObserver = mixer.$permissionStatus.sink { [weak self] status in
            defer { last = status }
            guard status == .authorized, last == .notDetermined || last == .denied else { return }
            DispatchQueue.main.async { self?.showPanel() }
        }
    }

    // MARK: - Showing and hiding

    @objc private func statusItemPressed(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showStatusBarMenu()
            return
        }
        if isShown {
            hidePanel()
        } else if Date().timeIntervalSince(lastOutsideHide) > 0.3 {
            showPanel()
        }
    }

    private func showStatusBarMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let muteOutputs = menuItem(mixer.allOutputsMuted ? "Unmute All Outputs" : "Mute All Outputs") { [weak self] in
            self?.mixer.toggleMuteAllOutputs()
        }
        muteOutputs.isEnabled = mixer.outputDevices.contains(where: \.supportsMute)
        menu.addItem(muteOutputs)
        let unmuteApps = menuItem("Unmute All Apps") { [weak self] in self?.mixer.unmuteAllApps() }
        unmuteApps.isEnabled = mixer.apps.contains { mixer.setting(for: $0).isMuted }
        menu.addItem(unmuteApps)
        menu.addItem(.separator())
        menu.addItem(menuItem("Settings…") { [weak self] in self?.openSettings() })
        menu.addItem(menuItem("Quit Soundtacle") { NSApp.terminate(nil) })

        guard let button = statusItem?.button else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 6), in: button)
    }

    private func menuItem(_ title: String, _ action: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(runMenuItem(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = action
        return item
    }

    @objc private func runMenuItem(_ item: NSMenuItem) {
        (item.representedObject as? @MainActor () -> Void)?()
    }

    func openSettings() {
        showPanel()
        state.showsSettings = true
    }

    func showPanel() {
        guard !isShown else { return }
        isShown = true
        UI.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        mixer.panelWillOpen()
        placeWindow()
        hostingView?.layoutSubtreeIfNeeded()
        UI.isPanelHidden = false
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        // The button clears its highlight at the end of the click.
        DispatchQueue.main.async { [weak self] in
            guard let self, isShown else { return }
            statusItem?.button?.highlight(true)
        }
        installEventMonitors()
    }

    func hidePanel() {
        guard isShown else { return }
        isShown = false
        UI.isPanelHidden = true
        mixer.panelDidClose()
        state.reset()
        NotificationCenter.default.post(name: .panelDidClose, object: nil)
        panel.orderOut(nil)
        panel.alphaValue = 1
        statusItem?.button?.highlight(false)
        removeEventMonitors()
    }

    /// Everything that closes the panel.
    private func installEventMonitors() {
        guard !eventMonitorsInstalled else { return }
        eventMonitorsInstalled = true

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            let location = NSEvent.mouseLocation
            Task { @MainActor in self?.outsideClick(at: location) }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.isShown, event.keyCode == 53, event.window === self.panel else {
                    return false
                }
                // Escape clears the filter first.
                if !self.state.filter.isEmpty, !self.state.showsSettings {
                    self.state.filter = ""
                } else {
                    self.hidePanel()
                }
                return true
            }
            return handled ? nil : event
        }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hidePanel() }
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self, self.isShown else { return }
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                if app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                    self.hidePanel()
                }
            }
        }
    }

    private func removeEventMonitors() {
        guard eventMonitorsInstalled else { return }
        eventMonitorsInstalled = false
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        globalClickMonitor = nil
        localKeyMonitor = nil
        for observer in [workspaceObserver, spaceObserver].compactMap({ $0 }) {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        workspaceObserver = nil
        spaceObserver = nil
    }

    private func outsideClick(at location: CGPoint) {
        guard isShown else { return }
        if pointerIsOnStatusItem(at: location) {
            return
        }
        lastOutsideHide = Date()
        hidePanel()
    }

    private func pointerIsOnStatusItem(at location: CGPoint) -> Bool {
        guard let button = statusItem?.button, let window = button.window else { return false }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil)).insetBy(dx: -3, dy: -3)
        return rect.contains(location)
    }

    // MARK: - Sizing and placement

    private func placeWindow() {
        let frame = windowFrame()
        // What is left for the list below the header and above the footer.
        let listHeight = min(UI.maxContentHeight, max(240, frame.height - 320))
        if listHeight != mixer.maxListHeight { mixer.maxListHeight = listHeight }
        let settingsHeight = max(240, frame.height - 60)
        if settingsHeight != mixer.maxSettingsHeight { mixer.maxSettingsHeight = settingsHeight }
        panel.setFrame(frame, display: false)
    }

    /// Below the menu bar icon and aligned with its right edge.
    private func windowFrame() -> NSRect {
        let buttonWindow = statusItem?.button?.window
        let screen = buttonWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let buttonFrame = buttonWindow?.frame
        let margin: CGFloat = 8
        let gap: CGFloat = 4

        var x: CGFloat
        var top: CGFloat
        // A hidden icon reports a frame away from the menu bar. Measure the
        // bar from the edge of the screen, because it may hide itself.
        let menuBarBottom = (screen?.frame.maxY ?? visible.maxY) - NSStatusBar.system.thickness
        if let buttonFrame, buttonFrame.width > 1, buttonFrame.minY >= min(menuBarBottom, visible.maxY) - 12,
           buttonFrame.maxX > visible.minX, buttonFrame.minX < visible.maxX {
            x = buttonFrame.maxX - UI.popupWidth + 2
            top = buttonFrame.minY - gap
        } else {
            x = visible.maxX - UI.popupWidth - margin
            top = visible.maxY - gap
        }
        x = min(max(x, visible.minX + margin), visible.maxX - UI.popupWidth - margin)
        let bottom = visible.minY + margin
        return NSRect(x: x.rounded(), y: bottom.rounded(), width: UI.popupWidth, height: (top - bottom).rounded())
            .insetBy(dx: -PanelWindow.shadowRoom, dy: 0)
    }
}
