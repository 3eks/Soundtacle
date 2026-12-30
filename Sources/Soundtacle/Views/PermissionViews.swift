import SwiftUI

/// The logo on its tile.
struct BrandMark: View {
    var size: CGFloat = 76

    var body: some View {
        TileShape(radius: size * 0.24)
            .frame(width: size, height: size)
            .overlay(
                Brand.mark.mask(
                    Image(nsImage: MenuBarMark.image)
                        .resizable()
                        .renderingMode(.template)
                        .scaledToFit()
                        .padding(size * 0.17)
                )
            )
            .accessibilityHidden(true)
    }
}

struct PermissionPromptView: View {
    @EnvironmentObject private var controller: MixerController

    var body: some View {
        PermissionLayout(
            title: "Welcome to Soundtacle",
            text: "Allow audio access to set the volume of each app.",
            button: "Continue",
            action: controller.requestPermission
        )
    }
}

struct PermissionDeniedView: View {
    var body: some View {
        PermissionLayout(
            title: "Audio Access Is Off",
            text: "Turn on Soundtacle in System Settings,\nunder Screen & System Audio Recording.",
            button: "Open System Settings",
            action: SystemAudioPermission.openSystemSettings
        )
    }
}

private struct PermissionLayout: View {
    let title: String
    let text: String
    let button: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            BrandMark()
            VStack(spacing: 6) {
                Text(title).font(.system(size: 18, weight: .semibold, design: .rounded))
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)
            }
            Button(action: action) {
                Text(button)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Brand.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    // The system style is gray while the permission dialog is open.
                    .background(Capsule().fill(Brand.accent))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 2)
        }
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 20)
    }
}
