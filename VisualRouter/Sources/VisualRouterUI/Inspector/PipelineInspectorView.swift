import SwiftUI
import VisualRouterCore
import VisualRouterPipeline

// MARK: - PipelinePreset

public enum PipelinePreset: String, CaseIterable, Identifiable, Sendable {
    case standard = "Standard"
    case cinematic = "Cinematic Warm"
    case noir = "Monochrome Noir"
    case vivid = "Vivid Punch"
    case vintage = "Vintage Cool"
    case bitcrush = "8-Bit Retro"

    public var id: String { rawValue }

    public var configuration: PipelineConfiguration {
        switch self {
        case .standard:
            return .passthrough
        case .cinematic:
            return PipelineConfiguration(
                brightness: 0.02,
                contrast: 1.15,
                saturation: 0.90,
                gamma: 1.05,
                colorTemperature: 5500,
                sharpenIntensity: 0.2
            )
        case .noir:
            return PipelineConfiguration(
                contrast: 1.35,
                saturation: 0.0,
                gamma: 0.95,
                sharpenIntensity: 0.4
            )
        case .vivid:
            return PipelineConfiguration(
                brightness: 0.04,
                contrast: 1.25,
                saturation: 1.45,
                sharpenIntensity: 0.3
            )
        case .vintage:
            return PipelineConfiguration(
                brightness: -0.02,
                contrast: 0.95,
                saturation: 0.80,
                gamma: 1.10,
                colorTemperature: 8000,
                blurRadius: 0.5
            )
        case .bitcrush:
            return PipelineConfiguration(
                contrast: 1.40,
                saturation: 1.20,
                isBitCrushEnabled: true,
                bitDepth: 3
            )
        }
    }
}

// MARK: - PipelineInspectorView

/// SwiftUI inspector interface for adjusting visual DSP pipeline parameters in real-time,
/// observing telemetry metrics, and viewing live frame histograms.
public struct PipelineInspectorView: View {

    @Binding public var configuration: PipelineConfiguration
    public var metrics: FrameMetrics?
    public var isRecording: Bool
    public var onReset: (() -> Void)?
    public var onPresetSelected: ((PipelinePreset) -> Void)?

    @State private var activePreset: PipelinePreset? = .standard
    @State private var selectedTab: InspectorTab = .color

    public enum InspectorTab: String, CaseIterable, Identifiable {
        case color = "Color"
        case spatial = "Spatial"
        case surgical = "Surgical"
        case geometry = "Geometry"

        public var id: String { rawValue }
    }

    public init(
        configuration: Binding<PipelineConfiguration>,
        metrics: FrameMetrics? = nil,
        isRecording: Bool = false,
        onReset: (() -> Void)? = nil,
        onPresetSelected: ((PipelinePreset) -> Void)? = nil
    ) {
        self._configuration = configuration
        self.metrics = metrics
        self.isRecording = isRecording
        self.onReset = onReset
        self.onPresetSelected = onPresetSelected
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header / Status bar
            telemetryHeader
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            // Presets row
            presetSelector
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color(nsColor: .windowBackgroundColor).opacity(0.6))

            Divider()

            // Tab Picker
            Picker("Inspector Section", selection: $selectedTab) {
                ForEach(InspectorTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            // Tab Content
            ScrollView {
                VStack(spacing: 16) {
                    switch selectedTab {
                    case .color:
                        colorControlsSection
                    case .spatial:
                        spatialControlsSection
                    case .surgical:
                        surgicalControlsSection
                    case .geometry:
                        geometryControlsSection
                    }

                    // Histogram visualizer
                    if let hist = metrics?.histogram, !hist.isEmpty {
                        histogramCard(histogram: hist)
                    }
                }
                .padding(16)
            }

            Divider()

            // Footer / Reset
            footerBar
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(nsColor: .controlBackgroundColor))
        }
        .frame(minWidth: 340, idealWidth: 380, minHeight: 520)
    }

    // MARK: - Telemetry Header

    private var telemetryHeader: some View {
        HStack(spacing: 16) {
            // FPS Badge
            VStack(alignment: .leading, spacing: 2) {
                Text("FRAME RATE")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    Circle()
                        .fill(fpsColor)
                        .frame(width: 8, height: 8)
                    Text(String(format: "%.1f FPS", metrics?.fps ?? 0.0))
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                }
            }

            Spacer()

            // Latency
            VStack(alignment: .trailing, spacing: 2) {
                Text("LATENCY")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                Text(String(format: "%.2f ms", metrics?.pipelineLatencyMs ?? 0.0))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
            }

            // Dropped Frames
            VStack(alignment: .trailing, spacing: 2) {
                Text("DROPPED")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                Text("\(metrics?.droppedFrames ?? 0)")
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle((metrics?.droppedFrames ?? 0) > 0 ? .red : .primary)
            }

            // Recording indicator
            if isRecording {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 8, height: 8)
                    Text("REC")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(.red)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.red.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
        }
    }

    private var fpsColor: Color {
        guard let fps = metrics?.fps else { return .secondary }
        if fps >= 55.0 { return .green }
        if fps >= 28.0 { return .yellow }
        return .red
    }

    // MARK: - Presets Selector

    private var presetSelector: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(PipelinePreset.allCases) { preset in
                    Button {
                        activePreset = preset
                        configuration = preset.configuration
                        onPresetSelected?(preset)
                    } label: {
                        Text(preset.rawValue)
                            .font(.system(size: 11, weight: activePreset == preset ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(activePreset == preset ? Color.accentColor.opacity(0.25) : Color(nsColor: .controlColor))
                            .foregroundStyle(activePreset == preset ? Color.accentColor : Color.primary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Color Controls

    private var colorControlsSection: some View {
        VStack(spacing: 12) {
            sliderRow(
                title: "Brightness",
                value: $configuration.brightness,
                range: -1.0...1.0,
                defaultVal: 0.0,
                format: "%+.2f"
            )

            sliderRow(
                title: "Contrast",
                value: $configuration.contrast,
                range: 0.0...4.0,
                defaultVal: 1.0,
                format: "%.2f×"
            )

            sliderRow(
                title: "Saturation",
                value: $configuration.saturation,
                range: 0.0...4.0,
                defaultVal: 1.0,
                format: "%.2f×"
            )

            sliderRow(
                title: "Hue Angle",
                value: $configuration.hue,
                range: 0.0...Float(2.0 * .pi),
                defaultVal: 0.0,
                format: "%.1f rad"
            )

            sliderRow(
                title: "Gamma",
                value: $configuration.gamma,
                range: 0.1...5.0,
                defaultVal: 1.0,
                format: "%.2f"
            )

            sliderRow(
                title: "Color Temp",
                value: $configuration.colorTemperature,
                range: 2000.0...10000.0,
                defaultVal: 6500.0,
                format: "%.0f K"
            )
        }
    }

    // MARK: - Spatial Controls

    private var spatialControlsSection: some View {
        VStack(spacing: 12) {
            sliderRow(
                title: "Sharpen",
                value: $configuration.sharpenIntensity,
                range: 0.0...2.0,
                defaultVal: 0.0,
                format: "%.2f"
            )

            sliderRow(
                title: "Blur Radius",
                value: $configuration.blurRadius,
                range: 0.0...50.0,
                defaultVal: 0.0,
                format: "%.1f px"
            )
        }
    }

    // MARK: - Surgical Controls

    private var surgicalControlsSection: some View {
        VStack(spacing: 14) {
            Toggle(isOn: $configuration.isHistogramOverlayEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Real-Time Histogram Overlay")
                        .font(.system(size: 12, weight: .medium))
                    Text("Draws 256-bin live histogram in the frame corner")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            Divider()

            Toggle(isOn: $configuration.isBitCrushEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bit-Crush / Posterize")
                        .font(.system(size: 12, weight: .medium))
                    Text("Quantizes pixel bit depth in real time")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            if configuration.isBitCrushEnabled {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Bit Depth")
                            .font(.system(size: 11, weight: .medium))
                        Spacer()
                        Text("\(configuration.bitDepth) bits (\(1 << configuration.bitDepth) levels)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    Slider(
                        value: Binding(
                            get: { Double(configuration.bitDepth) },
                            set: { configuration.bitDepth = Int($0) }
                        ),
                        in: 1...8,
                        step: 1
                    )
                }
                .padding(.leading, 12)
            }
        }
    }

    // MARK: - Geometry Controls

    private var geometryControlsSection: some View {
        VStack(spacing: 14) {
            sliderRow(
                title: "Scale Factor",
                value: $configuration.scaleFactor,
                range: 0.25...2.0,
                defaultVal: 1.0,
                format: "%.2f×"
            )

            sliderRow(
                title: "Rotation",
                value: $configuration.rotation,
                range: -180.0...180.0,
                defaultVal: 0.0,
                format: "%.0f°"
            )

            HStack(spacing: 12) {
                Toggle("Flip Horizontal", isOn: $configuration.flipHorizontal)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))

                Spacer()

                Toggle("Flip Vertical", isOn: $configuration.flipVertical)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
            }
        }
    }

    // MARK: - Histogram Card

    private func histogramCard(histogram: [Float]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("LUMINANCE HISTOGRAM")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)

            Canvas { context, size in
                guard !histogram.isEmpty else { return }
                let stepX = size.width / CGFloat(histogram.count)
                let maxVal = (histogram.max() ?? 1.0)

                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))

                for (idx, val) in histogram.enumerated() {
                    let normalizedH = CGFloat(val / maxVal) * size.height
                    let x = CGFloat(idx) * stepX
                    let y = size.height - normalizedH
                    path.addLine(to: CGPoint(x: x, y: y))
                }

                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()

                let gradient = Gradient(colors: [Color.cyan.opacity(0.7), Color.blue.opacity(0.3)])
                context.fill(path, with: .linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))

                var strokePath = Path()
                for (idx, val) in histogram.enumerated() {
                    let normalizedH = CGFloat(val / maxVal) * size.height
                    let x = CGFloat(idx) * stepX
                    let y = size.height - normalizedH
                    if idx == 0 {
                        strokePath.move(to: CGPoint(x: x, y: y))
                    } else {
                        strokePath.addLine(to: CGPoint(x: x, y: y))
                    }
                }
                context.stroke(strokePath, with: .color(.cyan), lineWidth: 1.0)
            }
            .frame(height: 70)
            .background(Color.black.opacity(0.4))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack {
            Button("Reset to Default") {
                configuration = .passthrough
                activePreset = .standard
                onReset?()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)

            Spacer()

            if let res = metrics?.captureResolution, res.width > 0 {
                Text("\(res.width) × \(res.height)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Reusable Slider Row

    private func sliderRow(
        title: String,
        value: Binding<Float>,
        range: ClosedRange<Float>,
        defaultVal: Float,
        format: String
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium))

                Spacer()

                Button {
                    value.wrappedValue = defaultVal
                } label: {
                    Text(String(format: format, value.wrappedValue))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(value.wrappedValue != defaultVal ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .help("Click to reset to default (\(String(format: format, defaultVal)))")
            }

            Slider(
                value: Binding(
                    get: { Double(value.wrappedValue) },
                    set: {
                        value.wrappedValue = Float($0)
                        activePreset = nil
                    }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound)
            )
        }
    }
}
