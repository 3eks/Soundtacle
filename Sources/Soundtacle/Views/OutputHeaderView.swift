import SwiftUI

extension OutputDeviceInfo {
    /// From well-known names, otherwise from the connection. The UID of the
    /// headphone jack is English even where macOS translates its name.
    var symbol: String {
        let name = "\(name) \(uid)".lowercased()
        let known = [
            ("airpods max", "airpods.max"), ("airpods pro", "airpods.pro"), ("airpods", "airpods"),
            ("homepod", "homepod.fill"), ("headphone", "headphones"), ("headset", "headphones"),
            ("beats", "headphones"), ("beyerdynamic", "headphones"), ("sennheiser", "headphones")
        ]
        if let match = known.first(where: { name.contains($0.0) }) { return match.1 }
        switch kind {
        case .builtIn: return "laptopcomputer"
        case .bluetooth: return "headphones"
        case .display: return "display"
        case .airPlay: return "airplay.audio"
        case .virtual: return "waveform"
        case .aggregate: return "square.stack.3d.up.fill"
        case .usb, .other: return "hifispeaker.fill"
        }
    }
}

/// The Mac's output. A click on its name unfolds the others.
struct OutputHeaderView: View {
    @EnvironmentObject private var controller: MixerController
    @Binding var showsDevices: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let device = controller.defaultOutput {
                current(device)
                Unfold(isOpen: showsDevices) {
                    FittingScrollView(limit: 190) {
                        VStack(spacing: 1) {
                            ForEach(controller.outputDevices.filter { !$0.isDefault }) { other in
                                OtherOutputRow(device: other) {
                                    controller.setDefaultOutput(other)
                                    showsDevices = false
                                }
                            }
                        }
                        .padding(.horizontal, OtherOutputRow.overhang)
                    }
                    .padding(.top, 6)
                }
                .padding(.horizontal, -OtherOutputRow.overhang)
            } else {
                Label("No output device", systemImage: "speaker.slash.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private func current(_ device: OutputDeviceInfo) -> some View {
        let isSilent = device.isMuted || (device.volume ?? 1) <= 0.001
        let canSwitch = controller.outputDevices.count > 1
        return VStack(spacing: 5) {
            HStack(spacing: 11) {
                Image(systemName: device.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .contentTransition(UI.reduceMotion ? .identity : .symbolEffect(.replace))
                    .animation(UI.expandAnimation, value: device.symbol)
                    .foregroundStyle(Brand.mark)
                    .frame(width: 32, height: 32)
                    .background(TileShape(radius: 8))
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)

                Button {
                    showsDevices.toggle()
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Playing on")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 5) {
                            Text(device.name)
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .lineLimit(1)
                            if canSwitch {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .rotationEffect(.degrees(showsDevices ? 180 : 0))
                                    .animation(UI.expandAnimation, value: showsDevices)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSwitch)
                .help(canSwitch ? (showsDevices ? "Hide the other outputs" : "Show the other outputs") : device.name)
                .accessibilityLabel("Output: \(device.name)")
                .accessibilityHint(canSwitch ? "Shows the other outputs" : "")

                if let volume = device.volume {
                    PercentText(value: volume, isMuted: isSilent)
                }
                if device.supportsMute {
                    MuteButtonView(isMuted: device.isMuted, level: device.volume ?? 1, targetName: device.name) {
                        controller.toggleMute(of: device)
                    }
                }
            }
            if let volume = device.volume {
                TentacleFader(
                    value: volume,
                    snap: { $1.snap(volume: $0) },
                    next: { min($1.next(after: volume, up: $0), 1) },
                    onChange: { controller.setOutputVolume($0, for: device) },
                    isMuted: isSilent,
                    isLive: controller.isPanelOpen && controller.apps.contains(where: \.isPlaying),
                    level: { controller.outputLevel },
                    step: controller.sliderStep,
                    label: "Volume of \(device.name)",
                    valueText: device.isMuted ? "Muted" : "\(Int((volume * 100).rounded())) percent"
                )
            } else {
                Text("Use the device's own volume control. App volumes still work here.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 3)
            }
        }
        .contextMenu {
            Button(controller.allOutputsMuted ? "Unmute All Outputs" : "Mute All Outputs") {
                controller.toggleMuteAllOutputs()
            }
            .disabled(!controller.outputDevices.contains(where: \.supportsMute))
        }
    }
}

struct PercentText: View {
    let value: Double
    var isMuted = false
    var isQuiet = false

    var body: some View {
        let percent = Int((value * 100).rounded())
        Text("\(percent)%")
            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
            .contentTransition(UI.reduceMotion ? .identity : .numericText(value: Double(percent)))
            .animation(UI.quickAnimation, value: percent)
            .foregroundStyle(isMuted ? AnyShapeStyle(.secondary) : AnyShapeStyle(isQuiet ? Color.secondary : value > 1.001 ? Brand.boost : Color.primary))
            .strikethrough(isMuted)
            .frame(minWidth: 40, alignment: .trailing)
            .accessibilityHidden(true)
    }
}

private struct OtherOutputRow: View {
    /// How far the hover surface reaches past the text on each side.
    static let overhang: CGFloat = 8

    @EnvironmentObject private var controller: MixerController
    let device: OutputDeviceInfo
    let onSelect: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onSelect) {
                HStack(spacing: 11) {
                    Image(systemName: device.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 36)
                    Text(device.name)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if isHovering {
                        Text("Play Here")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Brand.accent)
                    } else if let volume = device.volume {
                        Text(device.isMuted ? "Muted" : "\(Int((volume * 100).rounded()))%")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play on \(device.name)")
            if device.supportsMute {
                MuteButtonView(isMuted: device.isMuted, level: device.volume ?? 1, targetName: device.name) {
                    controller.toggleMute(of: device)
                }
            }
        }
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: UI.rowRadius, style: .continuous)
                .fill(isHovering ? UI.rowHover : .clear)
                .padding(.horizontal, -Self.overhang)
        )
        .onHover { isHovering = $0 }
        .clearsHover($isHovering)
    }
}
