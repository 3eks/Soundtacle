import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var controller: MixerController
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var updates: UpdateChecker
    @State private var confirmingReset = false
    @State private var isOverCoffee = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            group("General") {
                line("Open at login", symbol: "power", isOn: controller.launchAtLogin, isSpoken: false) {
                    toggle("Open at login", isOn: controller.launchAtLogin) { controller.setLaunchAtLogin($0) }
                }
                if let problem = controller.problem {
                    note(problem, isWarning: true)
                } else {
                    note("App volumes only apply while Soundtacle is running.")
                }
                line("Show the output at the top", symbol: "rectangle.topthird.inset.filled", isOn: controller.showsOutput, isSpoken: false) {
                    toggle("Show the output at the top", isOn: controller.showsOutput) { controller.setShowsOutput($0) }
                }
            }

            group("Design") {
                HStack(spacing: 8) {
                    ForEach(ThemePreference.allCases) { theme in
                        ThemeTile(theme: theme, isSelected: controller.theme == theme) { controller.setTheme(theme) }
                    }
                }
            }

            group("Faders") {
                line("Step size", symbol: "slider.horizontal.3", answersTo: controller.sliderStep.rawValue) {
                    Picker("Step size", selection: Binding(get: { controller.sliderStep }, set: controller.setSliderStep)) {
                        ForEach(SliderStep.allCases) { Text("\($0.rawValue)%").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                }
                note("Hold Option for fine control, double-click for 100%.")
            }

            group("Updates") {
                line("Check once a day", symbol: "arrow.triangle.2.circlepath", isOn: updates.isAutomatic, isBusy: updates.state == .checking, isSpoken: false) {
                    toggle("Check for updates once a day", isOn: updates.isAutomatic) { updates.isAutomatic = $0 }
                }
                line(updateStatus, symbol: "info.circle") { updateButton }
            }

            group("Reset") {
                line(
                    confirmingReset ? "Reset everything?" : "Apps, presets and settings",
                    symbol: "arrow.counterclockwise",
                    answersTo: confirmingReset ? 1 : 0
                ) {
                    if confirmingReset {
                        HStack(spacing: 6) {
                            Button("Cancel") { confirmingReset = false }.buttonStyle(PillButtonStyle())
                            Button("Reset") {
                                controller.resetEverything(updates: updates)
                                state.showsSettings = false
                            }
                            .buttonStyle(PillButtonStyle(tint: UI.danger, isFilled: true))
                        }
                    } else {
                        Button("Reset…") { confirmingReset = true }.buttonStyle(PillButtonStyle(tint: UI.danger))
                    }
                }
            } detail: {
                Unfold(isOpen: confirmingReset) {
                    note("Resets all apps and settings and deletes your own presets.").padding(.top, 9)
                }
            }
            .animation(UI.expandAnimation, value: confirmingReset)

            coffee
            about
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    // MARK: - Building blocks

    private func group(
        _ title: String, @ViewBuilder content: () -> some View, @ViewBuilder detail: () -> some View = { EmptyView() }
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 9, content: content)
                detail()
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(UI.tileFill))
        }
    }

    private static let symbolWidth: CGFloat = 20

    /// - Parameter change: a new value lets the symbol bounce.
    private func line(
        _ title: String,
        symbol: String? = nil,
        isOn: Bool = false,
        answersTo change: Int = 0,
        isBusy: Bool = false,
        isSpoken: Bool = true,
        @ViewBuilder control: () -> some View
    ) -> some View {
        HStack(spacing: 8) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isOn ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.secondary))
                    .symbolEffect(.bounce, options: .nonRepeating, value: UI.reduceMotion ? 0 : change + (isOn ? 1 : 0))
                    .symbolEffect(.rotate, isActive: isBusy && !UI.reduceMotion)
                    .frame(width: Self.symbolWidth)
                    .animation(UI.quickAnimation, value: isOn)
                    .accessibilityHidden(true)
            }
            // A switch has a label of its own for VoiceOver.
            Text(title).font(.system(size: 13)).accessibilityHidden(!isSpoken)
            Spacer(minLength: 8)
            control()
        }
        .frame(minHeight: 22)
    }

    private func note(_ text: String, isWarning: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, Self.symbolWidth + 8)
    }

    private func toggle(_ label: String, isOn: Bool, set: @escaping (Bool) -> Void) -> some View {
        Toggle(label, isOn: Binding(get: { isOn }, set: set))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .tint(Brand.accent)
    }

    // MARK: - Updates and about

    private var updateStatus: String {
        switch updates.state {
        case .idle: return "Version \(ProjectInfo.version)"
        case .checking: return "Checking…"
        case .upToDate: return "Version \(ProjectInfo.version) is up to date"
        case .failed: return "Could not check for updates"
        case .available(let version, _): return "Version \(version) is available"
        }
    }

    @ViewBuilder
    private var updateButton: some View {
        if case .available(_, let page) = updates.state {
            Button("Download") { NSWorkspace.shared.open(page) }.buttonStyle(PillButtonStyle(tint: Brand.accent))
        } else {
            Button("Check Now") { Task { await updates.check() } }
                .buttonStyle(PillButtonStyle())
                .disabled(updates.state == .checking)
        }
    }

    private var coffee: some View {
        Button { NSWorkspace.shared.open(ProjectInfo.supportURL) } label: {
            HStack(spacing: 11) {
                CoffeeCup(size: 30, isSteaming: isOverCoffee)
                    .foregroundStyle(Brand.accent)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Support Soundtacle with a Ko-fi").font(.system(size: 13, weight: .semibold))
                    Text("It's free, and made by one person.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isOverCoffee ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.secondary))
                    .offset(x: isOverCoffee ? 2 : 0, y: isOverCoffee ? -2 : 0)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isOverCoffee ? UI.rowHover : UI.tileFill))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .onHover { isOverCoffee = $0 }
        .clearsHover($isOverCoffee)
        .animation(UI.symbolAnimation, value: isOverCoffee)
        .help("Opens ko-fi.com in your browser")
    }

    private var about: some View {
        HStack(spacing: 8) {
            BrandMark(size: 26)
            Text("Soundtacle \(ProjectInfo.version)")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Source Code") { NSWorkspace.shared.open(ProjectInfo.repositoryURL) }.buttonStyle(PillButtonStyle())
            Button("Quit") { NSApplication.shared.terminate(nil) }.buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 4)
    }
}

private struct ThemeTile: View {
    let theme: ThemePreference
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                picture
                    .frame(height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(isSelected ? Brand.accent : UI.hairline, lineWidth: isSelected ? 2 : 1)
                    )
                Text(theme.label)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.96))
        .animation(UI.quickAnimation, value: isSelected)
        .accessibilityLabel("\(theme.label) design")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var picture: some View {
        switch theme {
        case .system: HStack(spacing: 0) { surface(dark: false); surface(dark: true) }
        case .light: surface(dark: false)
        case .dark: surface(dark: true)
        case .soundtacle: faders.background(Brand.tile).environment(\.colorScheme, .dark)
        }
    }

    private func surface(dark: Bool) -> some View {
        faders.background(dark ? Color(white: 0.16) : .white).environment(\.colorScheme, dark ? .dark : .light)
    }

    private var faders: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach([0.75, 0.45, 0.6], id: \.self) { length in
                GeometryReader { proxy in
                    Capsule()
                        .fill(LinearGradient(gradient: Brand.flow, startPoint: .leading, endPoint: .trailing))
                        .frame(width: proxy.size.width * length)
                }
                .frame(height: 3)
            }
        }
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
