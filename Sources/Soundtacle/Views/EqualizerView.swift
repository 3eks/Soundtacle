import SwiftUI

/// Preset menu and curve of one app.
struct EqualizerView: View {
    @EnvironmentObject private var controller: MixerController
    let app: AudioApp

    @State private var isNaming = false
    @State private var newName = ""

    var body: some View {
        let eq = controller.setting(for: app).eq
        let current = controller.preset(for: app)
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text("Equalizer").font(.system(size: 12, weight: .medium))
                Spacer(minLength: 6)
                Menu {
                    presetToggle(.none, current: current)
                    if !controller.customPresets.isEmpty {
                        Section("My Presets") {
                            ForEach(controller.customPresets) { presetToggle($0, current: current) }
                        }
                    }
                    ForEach(EQPreset.groups) { group in
                        Section(group.name) {
                            ForEach(group.presets) { presetToggle($0, current: current) }
                        }
                    }
                    Divider()
                    Button("Save This Curve…") {
                        newName = ""
                        isNaming = true
                    }
                    .disabled(current != nil)
                    if !controller.customPresets.isEmpty {
                        Menu("Delete Preset") {
                            ForEach(controller.customPresets) { preset in
                                Button(preset.name) { controller.remove(preset) }
                            }
                        }
                    }
                } label: {
                    Text(current?.name ?? "Custom").font(.system(size: 12))
                }
                .menuStyle(.button)
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel("Equalizer preset")
                .popover(isPresented: $isNaming, arrowEdge: .bottom) { nameField }
            }
            CurveEditor(gains: eq.gains, isActive: !eq.isFlat, step: controller.sliderStep) { band, gain in
                controller.setGain(gain, band: band, for: app)
            }
        }
    }
}

extension EqualizerView {
    private func presetToggle(_ preset: EQPreset, current: EQPreset?) -> some View {
        Toggle(preset.name, isOn: Binding(
            get: { current?.id == preset.id },
            set: { _ in controller.apply(preset, to: app) }
        ))
    }

    private var nameField: some View {
        HStack(spacing: 8) {
            TextField("Name of the preset", text: $newName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 160)
                .onSubmit(savePreset)
            Button("Save", action: savePreset).buttonStyle(PillButtonStyle(tint: Brand.accent))
                .disabled(trimmedName.isEmpty)
        }
        .padding(12)
    }

    private var trimmedName: String { newName.trimmingCharacters(in: .whitespaces) }

    private func savePreset() {
        guard !trimmedName.isEmpty else { return }
        controller.savePreset(name: newName, from: app)
        isNaming = false
    }
}

/// Ten bands on one curve, drawn from the filters the audio thread uses.
struct CurveEditor: View {
    let gains: [Double]
    let isActive: Bool
    let step: SliderStep
    let onChange: (Int, Double) -> Void

    @State private var draggedBand: Int?
    @State private var hoveredBand: Int?

    static let height: CGFloat = 112
    fileprivate static let inset: CGFloat = 14
    private static let names = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    /// The curve looks almost the same at other rates.
    fileprivate static let sampleRate = 48_000.0
    /// Neighboring bands add up to more than 12 dB.
    static let displayRange = -15.0...15.0
    private static let low = 24.0
    private static let high = 21_000.0
    fileprivate static let frequencies: [Double] = (0..<120).map { low * pow(high / low, Double($0) / 119) }

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { proxy in
                let size = proxy.size
                Curve(gains: GainVector(values: gains), isActive: isActive, focusedBand: draggedBand ?? hoveredBand)
                    .animation(draggedBand == nil ? UI.expandAnimation : nil, value: gains)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { drag(at: $0, size: size) }
                            .onEnded { _ in draggedBand = nil }
                    )
                    .simultaneousGesture(
                        SpatialTapGesture(count: 2).onEnded { onChange(band(at: $0.location.x, width: size.width), 0) }
                    )
                    .onContinuousHover { phase in
                        if case .active(let point) = phase {
                            hoveredBand = band(at: point.x, width: size.width)
                        } else {
                            hoveredBand = nil
                        }
                    }
            }
            .frame(height: Self.height)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(UI.insetFill))
            labels
        }
        .help("Drag the curve to shape the sound. Double-click a band to reset it.")
        .accessibilityElement(children: .ignore)
        .accessibilityChildren {
            ForEach(0..<EQSettings.bandCount, id: \.self) { band in
                Slider(value: Binding(get: { gains[band] }, set: { onChange(band, $0) }), in: EQSettings.gainRange, step: step.equalizerStep) {
                    Text("\(Self.names[band].replacingOccurrences(of: "k", with: " thousand")) hertz")
                }
                .accessibilityValue(String(format: "%+.0f decibels", gains[band]))
            }
        }
    }

    private var labels: some View {
        GeometryReader { proxy in
            ForEach(0..<EQSettings.bandCount, id: \.self) { band in
                let isFocused = band == (draggedBand ?? hoveredBand)
                Text(isFocused ? Self.decibels(gains[band]) : Self.names[band])
                    .font(.system(size: 10, weight: isFocused ? .bold : .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(isFocused ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(.secondary))
                    .fixedSize()
                    .position(x: Self.x(EQSettings.frequencies[band], width: proxy.size.width), y: 7)
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }

    private static func decibels(_ gain: Double) -> String {
        abs(gain) < 0.05 ? "0 dB" : String(format: "%+.1f", gain)
    }

    // MARK: - Geometry

    fileprivate static func x(_ frequency: Double, width: CGFloat) -> CGFloat {
        inset + (width - 2 * inset) * CGFloat(log(frequency / low) / log(high / low))
    }

    fileprivate static func y(_ gain: Double, height: CGFloat) -> CGFloat {
        let range = displayRange
        let clamped = min(max(gain, range.lowerBound), range.upperBound)
        return height * CGFloat((range.upperBound - clamped) / (range.upperBound - range.lowerBound))
    }

    private func band(at position: CGFloat, width: CGFloat) -> Int {
        EQSettings.frequencies.indices.min {
            abs(Self.x(EQSettings.frequencies[$0], width: width) - position) < abs(Self.x(EQSettings.frequencies[$1], width: width) - position)
        } ?? 0
    }

    private func drag(at gesture: DragGesture.Value, size: CGSize) {
        let band = draggedBand ?? band(at: gesture.startLocation.x, width: size.width)
        draggedBand = band
        // A click alone changes nothing.
        guard abs(gesture.translation.height) > 1.5 else { return }
        let range = Self.displayRange
        let raw = range.upperBound - Double(gesture.location.y / size.height) * (range.upperBound - range.lowerBound)
        let gain = (NSEvent.modifierFlags.contains(.option) ? .fine : step).snap(gain: raw)
        if gain != gains[band] { onChange(band, gain) }
    }
}

private struct Curve: View, Animatable {
    var gains: GainVector
    let isActive: Bool
    let focusedBand: Int?

    var animatableData: GainVector {
        get { gains }
        set { gains = newValue }
    }

    var body: some View {
        Canvas { context, size in draw(in: &context, size: size) }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let zero = CurveEditor.y(0, height: size.height)
        for gain in [-12.0, -6, 0, 6, 12] {
            var line = Path()
            line.move(to: CGPoint(x: CurveEditor.inset, y: CurveEditor.y(gain, height: size.height)))
            line.addLine(to: CGPoint(x: size.width - CurveEditor.inset, y: CurveEditor.y(gain, height: size.height)))
            context.stroke(line, with: .color(.primary.opacity(gain == 0 ? 0.22 : 0.07)), lineWidth: 1)
        }

        let response = EQCurve(gains: gains.values, sampleRate: CurveEditor.sampleRate).responseDB(at: CurveEditor.frequencies, sampleRate: CurveEditor.sampleRate)
        var curve = Path()
        curve.addLines(zip(CurveEditor.frequencies, response).map {
            CGPoint(x: CurveEditor.x($0, width: size.width), y: CurveEditor.y($1, height: size.height))
        })
        var area = curve
        area.addLine(to: CGPoint(x: size.width - CurveEditor.inset, y: zero))
        area.addLine(to: CGPoint(x: CurveEditor.inset, y: zero))
        area.closeSubpath()

        context.opacity = isActive ? 1 : 0.4
        let flow = GraphicsContext.Shading.linearGradient(
            Brand.flow,
            startPoint: CGPoint(x: CurveEditor.inset, y: 0),
            endPoint: CGPoint(x: size.width - CurveEditor.inset, y: 0)
        )
        var fill = context
        fill.opacity *= 0.2
        fill.fill(area, with: flow)
        context.stroke(curve, with: flow, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

        for band in gains.values.indices {
            let radius: CGFloat = band == focusedBand ? 6 : 4
            let center = CGPoint(x: CurveEditor.x(EQSettings.frequencies[band], width: size.width), y: CurveEditor.y(gains.values[band], height: size.height))
            let dot = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            context.fill(dot, with: .color(.white))
            context.stroke(dot, with: flow, lineWidth: 2)
        }
    }
}

/// All gains as one animatable value.
struct GainVector: VectorArithmetic {
    var values: [Double]

    static let zero = GainVector(values: [])

    static func + (lhs: GainVector, rhs: GainVector) -> GainVector { combine(lhs, rhs, +) }
    static func - (lhs: GainVector, rhs: GainVector) -> GainVector { combine(lhs, rhs, -) }

    mutating func scale(by factor: Double) {
        values = values.map { $0 * factor }
    }

    var magnitudeSquared: Double {
        values.reduce(0) { $0 + $1 * $1 }
    }

    /// `zero` has no bands, so a missing band counts as 0 dB.
    private static func combine(_ lhs: GainVector, _ rhs: GainVector, _ operation: (Double, Double) -> Double) -> GainVector {
        let count = max(lhs.values.count, rhs.values.count)
        return GainVector(values: (0..<count).map { band in
            operation(band < lhs.values.count ? lhs.values[band] : 0, band < rhs.values.count ? rhs.values[band] : 0)
        })
    }
}
