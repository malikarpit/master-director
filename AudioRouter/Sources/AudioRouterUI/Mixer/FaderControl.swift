import SwiftUI

/// Professional hardware-style vertical fader with non-linear dB taper,
/// tactile drag tracking, and double-click to unity ($0.0 \text{ dB}$).
public struct FaderControl: View {
    @Binding public var gain: Float
    public let onGainChanged: (Float) -> Void

    @State private var isDragging: Bool = false
    @State private var dragStartGain: Float = 1.0

    public init(gain: Binding<Float>, onGainChanged: @escaping (Float) -> Void) {
        self._gain = gain
        self.onGainChanged = onGainChanged
    }

    public var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geometry in
                let height = geometry.size.height
                let thumbHeight: CGFloat = 26
                let trackHeight = max(10, height - thumbHeight)
                let positionFraction = CGFloat(gainToFraction(gain))
                // Bottom is 0.0 fraction, top is 1.0 fraction
                let thumbY = trackHeight * (1.0 - positionFraction)

                ZStack(alignment: .top) {
                    // Fader Background Track
                    RoundedRectangle(cornerRadius: 3)
                        .fill(AppColorTokens.faderTrack)
                        .frame(width: 6, height: height)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3)
                                .stroke(AppColorTokens.cardBorderSubtle, lineWidth: 1)
                        )
                        .position(x: geometry.size.width / 2, y: height / 2)

                    // Unity (0 dB) Marker Tick
                    let unityY = trackHeight * (1.0 - CGFloat(gainToFraction(1.0))) + thumbHeight / 2
                    Rectangle()
                        .fill(AppColorTokens.accentCyan.opacity(0.6))
                        .frame(width: 14, height: 1.5)
                        .position(x: geometry.size.width / 2, y: unityY)

                    // Fader Cap (Thumb)
                    ZStack {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        AppColorTokens.faderThumbBorder,
                                        AppColorTokens.faderThumb,
                                        AppColorTokens.faderThumb.opacity(0.8)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(isDragging ? AppColorTokens.accentCyan : AppColorTokens.faderThumbBorder, lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.5), radius: 3, y: 2)

                        // Center white/cyan notch line
                        Rectangle()
                            .fill(isDragging ? AppColorTokens.accentCyan : Color.white.opacity(0.85))
                            .frame(width: 18, height: 2)
                    }
                    .frame(width: 32, height: thumbHeight)
                    .position(x: geometry.size.width / 2, y: thumbY + thumbHeight / 2)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if !isDragging {
                                    isDragging = true
                                    dragStartGain = gain
                                }
                                let deltaY = -value.translation.height
                                let fractionDelta = Float(deltaY / trackHeight)
                                let startFraction = gainToFraction(dragStartGain)
                                let newFraction = max(0.0, min(1.0, startFraction + fractionDelta))
                                let newGain = fractionToGain(newFraction)
                                self.gain = newGain
                                onGainChanged(newGain)
                            }
                            .onEnded { _ in
                                isDragging = false
                            }
                    )
                    .onTapGesture(count: 2) {
                        // Double click snaps to Unity (0.0 dB / 1.0 linear)
                        self.gain = 1.0
                        onGainChanged(1.0)
                    }
                }
            }
            .frame(height: AppLayout.faderHeight)

            // dB Text Readout
            Text(currentDBReadout)
                .font(AppTypography.numericReadout)
                .foregroundColor(gain > 1.05 ? AppColorTokens.accentCyan : AppColorTokens.textPrimary)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 3)
                        .fill(AppColorTokens.cardSurface)
                )
        }
    }

    private var currentDBReadout: String {
        let db = MixerCommandAdapter.linearToDB(gain)
        return MixerCommandAdapter.formatDB(db)
    }

    /// Maps linear gain to fader position fraction [0.0 ... 1.0].
    /// Unity (1.0 linear = 0 dB) sits at fraction 0.70.
    private func gainToFraction(_ g: Float) -> Float {
        if g <= 0.0001 { return 0.0 }
        let db = 20.0 * log10(g)
        if db <= -60.0 { return 0.0 }

        if db <= 0.0 {
            // Map -60 dB ... 0 dB to 0.0 ... 0.70
            return (db + 60.0) / 60.0 * 0.70
        } else {
            // Map 0 dB ... +12 dB to 0.70 ... 1.0
            return 0.70 + (db / 12.0) * 0.30
        }
    }

    /// Maps fader position fraction [0.0 ... 1.0] back to linear gain.
    private func fractionToGain(_ f: Float) -> Float {
        if f <= 0.01 { return 0.0 }

        let db: Float
        if f <= 0.70 {
            db = (f / 0.70) * 60.0 - 60.0
        } else {
            db = ((f - 0.70) / 0.30) * 12.0
        }

        return pow(10.0, db / 20.0)
    }
}
