import AppKit
import SwiftUI

@main
struct SoundtacleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        let mixer = MixerController()
        let updates = UpdateChecker()
        let panelController = PanelController(mixer: mixer, updates: updates, state: PanelState())
        AppDelegate.panel = panelController
        DispatchQueue.main.async {
            panelController.start()
            updates.start()
            // First launch. The menu bar needs a moment to place the icon.
            if mixer.permissionStatus == .notDetermined {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { panelController.showPanel() }
            }
        }
    }

    var body: some Scene {
        // SwiftUI wants a scene. The panel belongs to `PanelController`.
        Settings {
            EmptyView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var panel: PanelController?

    /// Also the way in when the menu bar is too full to show the icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        Self.panel?.showPanel()
        return false
    }
}
