import SwiftUI

/// Output, equalizer and balance of one app.
struct SoundDrawerView: View {
    @EnvironmentObject private var controller: MixerController
    let app: AudioApp

    var body: some View {
        let setting = controller.setting(for: app)
        VStack(spacing: 12) {
            OutputPicker(app: app)
            EqualizerView(app: app)
            HStack(spacing: 8) {
                // As wide as the value on the right, which centers the slider.
                Text("Balance").font(.system(size: 12, weight: .medium)).frame(width: 62, alignment: .leading)
                Spacer(minLength: 8)
                BalanceSlider(
                    value: Binding(
                        get: { controller.setting(for: app).balance },
                        set: { controller.setBalance($0, for: app) }
                    ),
                    step: controller.sliderStep,
                    isActive: !setting.isMuted,
                    label: "Balance of \(app.name)",
                    valueDescription: Balance.label(for: setting.balance)
                )
                .frame(width: 170)
                Spacer(minLength: 8)
                Text(Balance.label(for: setting.balance))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 62, alignment: .trailing)
            }
        }
    }
}

private struct OutputPicker: View {
    @EnvironmentObject private var controller: MixerController
    let app: AudioApp

    var body: some View {
        let routing = controller.setting(for: app).routing
        let isMulti = routing.mode == .multi
        let missing = controller.missingDevices(for: app)
        let rows = controller.outputDevices.count + missing.count + (isMulti ? 0 : 1)
        VStack(spacing: 6) {
            HStack {
                Text("Output").font(.system(size: 12, weight: .medium))
                Spacer()
                Picker("Number of outputs", selection: Binding(
                    get: { routing.mode },
                    set: { controller.setRoutingMode($0, for: app) }
                )) {
                    Text("Single").tag(Routing.Mode.single)
                    Text("Multi").tag(Routing.Mode.multi)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            RowStack(count: Double(rows), spacing: 0) {
                if !isMulti {
                    let own = controller.ownOutput(of: app)
                    OutputRow(
                        name: own == nil ? "Same as the Mac" : "Chosen by the App",
                        detail: (own ?? controller.defaultOutput)?.name,
                        symbol: "speaker.wave.2.fill", isOn: routing.followsSystem, isMulti: false
                    ) { controller.useSystemOutput(for: app) }
                }
                ForEach(controller.outputDevices) { device in
                    OutputRow(
                        name: device.name, symbol: device.symbol,
                        isOn: routing.deviceUIDs.contains(device.uid), isMulti: isMulti
                    ) { controller.select(device.uid, for: app) }
                }
                ForEach(missing, id: \.uid) { device in
                    OutputRow(
                        name: device.name, detail: "Not connected", symbol: "speaker.slash.fill",
                        isOn: true, isMulti: isMulti
                    ) { controller.select(device.uid, for: app) }
                }
            }
            .animation(UI.expandAnimation, value: rows)
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(UI.insetFill))
        }
    }
}

private struct OutputRow: View {
    let name: String
    var detail: String?
    let symbol: String
    let isOn: Bool
    let isMulti: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isOn ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.secondary))
                    .frame(width: 20)
                Text(name).font(.system(size: 12, weight: isOn ? .medium : .regular))
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary) }
                Spacer(minLength: 4)
                if isMulti {
                    Image(systemName: isOn ? "checkmark.square.fill" : "square")
                        .foregroundStyle(isOn ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.secondary))
                } else if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Brand.accent)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .rowHover(isHovering, radius: 8)
        .onHover { isHovering = $0 }
        .clearsHover($isHovering)
        .accessibilityLabel(detail.map { "\(name), \($0)" } ?? name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
