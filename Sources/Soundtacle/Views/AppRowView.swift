import SwiftUI

struct AppRowView: View {
    @EnvironmentObject private var controller: MixerController
    let app: AudioApp
    let isExpanded: Bool
    let onToggle: () -> Void

    @State private var isHovering = false

    var body: some View {
        let setting = controller.setting(for: app)
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Image(nsImage: app.icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 36, height: 36)
                    .saturation(app.isPlaying ? 1 : 0.2)
                    .opacity(app.isPlaying ? 1 : 0.6)
                    .accessibilityHidden(true)
                VStack(spacing: 1) {
                    titleLine(setting)
                    fader(setting)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 7)
            .padding(.bottom, 4)

            Unfold(isOpen: isExpanded) {
                SoundDrawerView(app: app)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isExpanded ? UI.rowExpanded : (isHovering ? UI.rowHover : .clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(UI.rowExpandedStroke, lineWidth: 0.5)
                .opacity(isExpanded ? 1 : 0)
        )
        .onHover { isHovering = $0 }
        .clearsHover($isHovering)
        .animation(UI.hoverAnimation, value: isHovering)
        .animation(UI.expandAnimation, value: isExpanded)
        .contextMenu { menu(setting) }
    }

    private func titleLine(_ setting: AppAudioSetting) -> some View {
        HStack(spacing: 6) {
            Text(app.name)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(app.isPlaying ? .primary : .secondary)
                .lineLimit(1)
                .layoutPriority(1)
                .help(app.name)
            tags(setting)
            Spacer(minLength: 2)
            PercentText(value: setting.volume, isMuted: setting.isMuted, isQuiet: !app.isPlaying)
                .layoutPriority(2)
            MuteButtonView(isMuted: setting.isMuted, level: setting.volume, targetName: app.name) {
                controller.toggleMute(for: app)
            }
            IconButton(
                systemName: "chevron.down",
                size: 24,
                iconSize: 10,
                tint: isExpanded ? Brand.accent : nil,
                isFilled: true,
                turn: isExpanded ? 180 : 0,
                help: isExpanded ? "Close the sound options of \(app.name)" : "Sound options of \(app.name)",
                action: onToggle
            )
        }
    }

    @ViewBuilder
    private func tags(_ setting: AppAudioSetting) -> some View {
        HStack(spacing: 4) {
            if let route = controller.outputSummary(for: app) {
                TagView(text: route, symbol: "arrow.turn.up.right")
            }
            if !setting.eq.isFlat { TagView(text: controller.preset(for: app)?.name ?? "EQ", tint: Brand.accent) }
            if !Balance.isCentered(setting.balance) {
                TagView(text: "\(setting.balance < 0 ? "L" : "R") \(Int((abs(setting.balance) * 100).rounded()))")
            }
        }
        .frame(maxHeight: 18)
        .clipped()
    }

    private func fader(_ setting: AppAudioSetting) -> some View {
        TentacleFader(
            value: VolumeScale.position(for: setting.volume),
            snap: { VolumeScale.position(for: $1.snap(volume: VolumeScale.volume(at: $0))) },
            next: { VolumeScale.position(for: $1.next(after: setting.volume, up: $0)) },
            onChange: { controller.setVolume(VolumeScale.volume(at: $0), for: app) },
            unity: VolumeScale.unity,
            isMuted: setting.isMuted,
            isLive: app.isPlaying && controller.isPanelOpen,
            level: { controller.level(for: app) },
            step: controller.sliderStep,
            label: "Volume of \(app.name)",
            valueText: setting.isMuted ? "Muted" : "\(setting.percent) percent",
            onReset: { controller.setVolume(1, for: app) }
        )
        .opacity(app.isPlaying ? 1 : 0.6)
    }

    @ViewBuilder
    private func menu(_ setting: AppAudioSetting) -> some View {
        Button(setting.isMuted ? "Unmute" : "Mute") { controller.toggleMute(for: app) }
        Button("Mute All Others") { controller.muteOthers(except: app) }
            .disabled(controller.apps.count < 2)
        Menu("Set Volume") {
            ForEach([25, 50, 75, 100, 150, 200, 300, 400], id: \.self) { percent in
                Button("\(percent)%") { controller.setVolume(Double(percent) / 100, for: app) }
            }
        }
        Divider()
        Button("Reset") { controller.reset(app) }
            .disabled(!setting.isModified)
    }
}
