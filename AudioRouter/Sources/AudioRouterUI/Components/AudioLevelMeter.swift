import SwiftUI

/// Professional segmented vertical LED level meter with floating peak hold.
public struct AudioLevelMeter: View {
    public let levelLinear: Float
    public let showReadout: Bool

    @State private var heldPeak: Float = 0.0
    @State private var peakDecayTimer: Double = 0.0

    public init(levelLinear: Float, showReadout: Bool = true) {
        self.levelLinear = levelLinear
        self.showReadout = showReadout
    }

    public var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geometry in
                let height = geometry.size.height
                let width = geometry.size.width
                let currentFraction = CGFloat(fractionFromLinear(levelLinear))
                let peakFraction = CGFloat(fractionFromLinear(heldPeak))

                ZStack(alignment: .bottom) {
                    // Meter Track Background
                    RoundedRectangle(cornerRadius: 2)
                        .fill(AppColorTokens.meterTrack)
                        .frame(width: width, height: height)

                    // Active LED Gradient Fill
                    RoundedRectangle(cornerRadius: 2)
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: AppColorTokens.meterGreen, location: 0.0),
                                    .init(color: AppColorTokens.meterGreen, location: 0.70),
                                    .init(color: AppColorTokens.meterAmber, location: 0.85),
                                    .init(color: AppColorTokens.meterOrange, location: 0.95),
                                    .init(color: AppColorTokens.meterRed, location: 1.0)
                                ],
                                startPoint: .bottom,
                                endPoint: .top
                            )
                        )
                        .frame(width: width, height: max(0, height * currentFraction))
                        .animation(.easeOut(duration: 0.08), value: currentFraction)

                    // Floating Peak Hold Line
                    if peakFraction > 0.02 {
                        Rectangle()
                            .fill(AppColorTokens.peakHoldLine)
                            .frame(width: width, height: 1.5)
                            .offset(y: -height * peakFraction)
                            .shadow(color: .white.opacity(0.6), radius: 1)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 2))
                .onChange(of: levelLinear) { _, newLevel in
                    updatePeakHold(newLevel: newLevel)
                }
            }
            .frame(width: AppLayout.meterWidth)

            if showReadout {
                Text(readoutString)
                    .font(AppTypography.numericReadoutSmall)
                    .foregroundColor(AppColorTokens.textSecondary)
                    .frame(width: 32)
            }
        }
    }

    private var readoutString: String {
        if levelLinear <= 0.0001 {
            return "-∞"
        }
        let db = 20.0 * log10(max(0.0001, levelLinear))
        if db >= 0.0 {
            return String(format: "+%.1f", db)
        } else {
            return String(format: "%.1f", db)
        }
    }

    private func fractionFromLinear(_ linear: Float) -> Float {
        if linear <= 0.0001 { return 0.0 }
        let db = 20.0 * log10(linear)
        // Map -60 dB ... +3 dB to 0.0 ... 1.0
        let normalized = (db + 60.0) / 63.0
        return max(0.0, min(1.0, normalized))
    }

    private func updatePeakHold(newLevel: Float) {
        if newLevel > heldPeak {
            heldPeak = newLevel
            peakDecayTimer = 1.2
        } else if peakDecayTimer > 0 {
            peakDecayTimer -= 0.08
        } else {
            // Decay peak at ~20 dB/sec
            heldPeak = max(0.0, heldPeak * 0.92)
        }
    }
}
