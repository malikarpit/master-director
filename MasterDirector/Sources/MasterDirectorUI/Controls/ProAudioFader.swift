import SwiftUI

/// Carrier-grade logarithmic decibel audio fader with integrated stereo PPM peak meters,
/// double-click snap to Unity Gain (0 dB), and Shift-drag precision fine-trimming.
public struct ProAudioFader: View {
    public let channelIndex: Int
    public let channelName: String
    @Binding public var level: Float          // Normalized 0.0 ... 1.0 (where 0.85 is 0dB Unity)
    public let meterLeft: Float
    public let meterRight: Float
    public let isMuted: Bool
    public let isSoloed: Bool
    public let onMuteToggle: () -> Void
    public let onSoloToggle: () -> Void

    @State private var isDragging: Bool = false
    @State private var dragStartLevel: Float = 0.0
    @State private var isShiftPressed: Bool = false

    public init(
        channelIndex: Int,
        channelName: String,
        level: Binding<Float>,
        meterLeft: Float,
        meterRight: Float,
        isMuted: Bool,
        isSoloed: Bool,
        onMuteToggle: @escaping () -> Void,
        onSoloToggle: @escaping () -> Void
    ) {
        self.channelIndex = channelIndex
        self.channelName = channelName
        self._level = level
        self.meterLeft = meterLeft
        self.meterRight = meterRight
        self.isMuted = isMuted
        self.isSoloed = isSoloed
        self.onMuteToggle = onMuteToggle
        self.onSoloToggle = onSoloToggle
    }

    public var body: some View {
        VStack(spacing: 8) {
            // Channel Header & dB readout
            VStack(spacing: 2) {
                Text(channelName)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .lineLimit(1)

                Text(formattedDbString(from: level))
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(dbTextColor(from: level))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.black.opacity(0.4))
                    .cornerRadius(3)
            }

            // Fader Track + Stereo Meter Strip
            HStack(spacing: 6) {
                // Scale Markings
                faderScaleView
                    .frame(width: 22, height: 160)

                // Fader Groove & Thumb
                GeometryReader { geo in
                    let trackHeight = geo.size.height
                    let thumbHeight: CGFloat = 34
                    let usableHeight = trackHeight - thumbHeight
                    let thumbY = usableHeight * CGFloat(1.0 - level)

                    ZStack(alignment: .top) {
                        // Center guide line
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.black.opacity(0.6))
                            .frame(width: 4)
                            .overlay(
                                RoundedRectangle(cornerRadius: 1.5)
                                    .stroke(Color.white.opacity(0.1), lineWidth: 0.5)
                            )
                            .frame(maxHeight: .infinity)

                        // 0dB Unity reference line
                        let unityY = usableHeight * (1.0 - 0.85) + (thumbHeight / 2)
                        Rectangle()
                            .fill(Color.white.opacity(0.35))
                            .frame(width: 14, height: 1)
                            .position(x: geo.size.width / 2, y: unityY)

                        // Tactile Fader Thumb
                        faderThumbView
                            .frame(width: 32, height: thumbHeight)
                            .offset(y: thumbY)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        if !isDragging {
                                            isDragging = true
                                            dragStartLevel = level
                                        }
                                        // Detect Shift key for 5x fine tuning
                                        let isFine = NSEvent.modifierFlags.contains(.shift)
                                        let deltaY = -Float(value.translation.height)
                                        let sensitivity: Float = isFine ? 0.001 : 0.005
                                        let newLevel = dragStartLevel + (deltaY * sensitivity)
                                        level = max(0.0, min(1.0, newLevel))
                                    }
                                    .onEnded { _ in
                                        isDragging = false
                                    }
                            )
                            .onTapGesture(count: 2) {
                                // Double-click snap to 0dB Unity Gain
                                level = 0.85
                            }
                    }
                }
                .frame(width: 32, height: 160)

                // Stereo PPM Meters
                HStack(spacing: 2) {
                    HighPerformancePPMCanvas(
                        level: isMuted ? 0.0 : meterLeft,
                        peakHold: isMuted ? 0.0 : meterLeft,
                        showScale: false,
                        orientation: .vertical
                    )
                    .frame(width: 6, height: 160)

                    HighPerformancePPMCanvas(
                        level: isMuted ? 0.0 : meterRight,
                        peakHold: isMuted ? 0.0 : meterRight,
                        showScale: false,
                        orientation: .vertical
                    )
                    .frame(width: 6, height: 160)
                }
            }
            .padding(.vertical, 4)

            // Solo / Mute Buttons
            HStack(spacing: 4) {
                Button(action: onSoloToggle) {
                    Text("S")
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .frame(width: 22, height: 18)
                        .background(isSoloed ? Color.yellow : Color.white.opacity(0.1))
                        .foregroundColor(isSoloed ? Color.black : Color.secondary)
                        .cornerRadius(3)
                }
                .buttonStyle(.plain)

                Button(action: onMuteToggle) {
                    Text("M")
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .frame(width: 22, height: 18)
                        .background(isMuted ? Color.red : Color.white.opacity(0.1))
                        .foregroundColor(isMuted ? Color.white : Color.secondary)
                        .cornerRadius(3)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(white: 0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                )
        )
    }

    // MARK: - Subviews

    private var faderThumbView: some View {
        ZStack {
            // Aluminum body
            RoundedRectangle(cornerRadius: 3)
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.35), Color(white: 0.22), Color(white: 0.28)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(Color.white.opacity(0.3), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.6), radius: 2, x: 0, y: 1)

            // Center indicator stripe
            Rectangle()
                .fill(isMuted ? Color.red : Color.white)
                .frame(width: 26, height: 2)

            // Grip ridges
            VStack(spacing: 2) {
                Rectangle().fill(Color.black.opacity(0.4)).frame(width: 20, height: 1)
                Rectangle().fill(Color.white.opacity(0.2)).frame(width: 20, height: 1)
                Spacer().frame(height: 6)
                Rectangle().fill(Color.black.opacity(0.4)).frame(width: 20, height: 1)
                Rectangle().fill(Color.white.opacity(0.2)).frame(width: 20, height: 1)
            }
        }
    }

    private var faderScaleView: some View {
        VStack(alignment: .trailing, spacing: 0) {
            scaleLabel("+6")
            Spacer()
            scaleLabel("0", highlight: true)
            Spacer()
            scaleLabel("-6")
            Spacer()
            scaleLabel("-12")
            Spacer()
            scaleLabel("-24")
            Spacer()
            scaleLabel("-48")
            Spacer()
            scaleLabel("-∞")
        }
    }

    private func scaleLabel(_ text: String, highlight: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 7, weight: highlight ? .bold : .regular, design: .monospaced))
            .foregroundColor(highlight ? .white : Color(white: 0.5))
    }

    private func formattedDbString(from norm: Float) -> String {
        if norm <= 0.001 { return "-∞ dB" }
        let db: Float
        if norm >= 0.85 {
            db = (norm - 0.85) / 0.15 * 6.0
        } else {
            db = (norm / 0.85 * 54.0) - 54.0
        }
        if abs(db) < 0.05 { return " 0.0 dB" }
        return String(format: "%+.1f dB", db)
    }

    private func dbTextColor(from norm: Float) -> Color {
        if norm > 0.86 { return Color.red }
        if norm >= 0.84 && norm <= 0.86 { return Color.green }
        return Color.white.opacity(0.85)
    }
}
