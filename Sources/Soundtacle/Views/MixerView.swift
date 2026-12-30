import SwiftUI

/// Reset when the panel closes.
@MainActor
final class PanelState: ObservableObject {
    @Published var expandedApp: String?
    @Published var showsSettings = false
    @Published var showsDevices = false
    @Published var filter = ""

    func reset() {
        expandedApp = nil
        showsSettings = false
        showsDevices = false
        filter = ""
    }
}

/// The content of the panel.
struct MixerView: View {
    @EnvironmentObject private var controller: MixerController
    @EnvironmentObject private var state: PanelState

    @FocusState private var searchFocused: Bool

    private static let searchThreshold = 7

    var body: some View {
        VStack(spacing: 0) {
            switch controller.permissionStatus {
            case .notDetermined: PermissionPromptView()
            case .denied: PermissionDeniedView()
            case .authorized: pages
            }
        }
        .frame(width: UI.popupWidth)
        .tint(Brand.accent)
        .symbolRenderingMode(.monochrome)
        .background(keyboardCommands)
    }

    private var pages: some View {
        PageSwitch(showsSecond: state.showsSettings) {
            VStack(spacing: 0) {
                if controller.showsOutput {
                    OutputHeaderView(showsDevices: $state.showsDevices)
                    hairline
                }
                ScrollViewReader { list in
                    FittingScrollView(limit: controller.maxListHeight) { appList(in: list) }
                }
                NoticeView()
                hairline
                footer
            }
        } second: {
            VStack(spacing: 0) {
                settingsHeader
                hairline
                FittingScrollView(limit: controller.maxSettingsHeight) { SettingsView() }
            }
        }
    }

    // MARK: - Frame

    /// Invisible buttons for the keyboard shortcuts.
    private var keyboardCommands: some View {
        Group {
            Button("Settings") { state.showsSettings.toggle() }
                .keyboardShortcut(",", modifiers: .command)
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
            Button("Filter apps") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(state.showsSettings || !showsSearch)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .focusable(false)
        .accessibilityHidden(true)
    }

    private var settingsHeader: some View {
        HStack(spacing: 6) {
            IconButton(systemName: "chevron.left", size: 28, hover: .nudge(x: -2), help: "Back to the mixer") {
                state.showsSettings = false
            }
            Text("Settings").font(.system(size: 14, weight: .semibold, design: .rounded))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
    }

    private var hairline: some View {
        Rectangle().fill(UI.hairline).frame(height: 1)
    }

    // MARK: - Apps

    private var showsSearch: Bool {
        controller.apps.count >= Self.searchThreshold || !state.filter.isEmpty
    }

    private var filteredApps: [AudioApp] {
        let query = state.filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return controller.apps }
        return controller.apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private func appList(in list: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            Unfold(isOpen: showsSearch) { searchField }
            Unfold(isOpen: controller.apps.isEmpty) {
                MessageView(image: Image(nsImage: MenuBarMark.image), title: "All Quiet", text: "Play something and the app shows up here.")
            }
            Unfold(isOpen: filteredApps.isEmpty && !controller.apps.isEmpty) {
                MessageView(image: Image(systemName: "magnifyingglass"), title: "No Match", text: "No app in the list has this name.")
            }
            RowStack(count: Double(filteredApps.count)) {
                ForEach(filteredApps) { app in
                    AppRowView(app: app, isExpanded: state.expandedApp == app.id) {
                        state.expandedApp = state.expandedApp == app.id ? nil : app.id
                    }
                    // Keeps the options in view while a row opens.
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                        guard state.expandedApp == app.id else { return }
                        list.scrollTo(app.id, anchor: height > controller.maxListHeight ? .top : nil)
                    }
                    .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(UI.quickAnimation)))
                }
            }
            .animation(UI.expandAnimation, value: filteredApps.map(\.id))
        }
        .padding(.horizontal, UI.contentPadding)
        .padding(.vertical, 8)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Filter apps", text: $state.filter)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searchFocused)
            if !state.filter.isEmpty {
                IconButton(systemName: "xmark.circle.fill", size: 16, iconSize: 10, help: "Clear the filter") { state.filter = "" }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Capsule().fill(UI.insetFill))
        .padding(.horizontal, 6)
        .padding(.bottom, 6)
    }

    // MARK: - Bottom

    private var footer: some View {
        HStack(spacing: 0) {
            CoffeeButton()
            Spacer()
            StarButton().padding(.trailing, 4)
            IconButton(systemName: "gearshape", size: 28, iconSize: 13, hover: .turn(60), help: "Settings") {
                state.showsSettings = true
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 16)
        .frame(height: 42)
    }
}

private struct MessageView: View {
    let image: Image
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 5) {
            image
                .resizable()
                .scaledToFit()
                .frame(width: 40, height: 40)
                .foregroundStyle(LinearGradient(gradient: Brand.flow, startPoint: .leading, endPoint: .trailing))
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 14, weight: .semibold, design: .rounded))
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 30)
    }
}

/// The line above the footer. Undo comes before problems.
private struct NoticeView: View {
    private enum Notice: Equatable {
        case undo(String)
        case problem(String)
    }

    @EnvironmentObject private var controller: MixerController
    /// Still readable while the line closes.
    @State private var last: Notice?

    private var current: Notice? {
        if let label = controller.undoLabel { return .undo(label) }
        return controller.message.map { .problem($0) }
    }

    var body: some View {
        Unfold(isOpen: current != nil) {
            switch current ?? last {
            case .undo(let label): undo(label)
            case .problem(let text): problem(text)
            case nil: EmptyView()
            }
        }
        .onChange(of: current, initial: true) { _, notice in
            guard let notice else { return }
            last = notice
            guard case .undo(let label) = notice else { return }
            NSAccessibility.post(
                element: NSApp as Any, notification: .announcementRequested,
                userInfo: [.announcement: "\(label). Command-Z undoes it.", .priority: NSAccessibilityPriorityLevel.high.rawValue]
            )
        }
    }

    private func undo(_ label: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Button("Undo") { controller.undo() }
                .buttonStyle(PillButtonStyle(tint: Brand.accent))
                .keyboardShortcut("z", modifiers: .command)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
    }

    private func problem(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
            Text(text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }
}
