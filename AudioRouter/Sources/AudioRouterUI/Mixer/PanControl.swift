import SwiftUI

/// Center-detented stereo balance / pan slider control.
public struct PanControl: View {
    @Binding public var balance: Float
    public let onBalanceChanged: (Float) -> Void

    @State private var isDragging: Bool = false
    @State private var startBalance: Float = 0.0

    public init(balance: Binding<Float>, onBalanceChanged: @escaping (Float) -> Void) {
        self._balance = balance
        self.onBalanceChanged = onBalanceChanged
    }

    public var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geometry in
                let width = geometry.size.width
                let thumbWidth: CGFloat = 12
                let trackWidth = max(10, width - thumbWidth)
                let fraction = CGFloat((balance + 1.0) / 2.0)
                let thumbX = trackWidth * fraction

                ZStack(alignment: .leading) {
                    // Track Background
                    RoundedRectangle(cornerRadius: 2)
                        .fill(AppColorTokens.faderTrack)
                        .frame(width: width, height: 4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 2)
                                .stroke(AppColorTokens.cardBorderSubtle, lineWidth: 1)
                        )

                    // Center Detent Line
                    Rectangle()
                        .fill(AppColorTokens.cardBorder)
                        .frame(width: 1.5, height: 8)
                        .position(x: width / 2, y: geometry.size.height / 2)

                    // Thumb Indicator
                    RoundedRectangle(cornerRadius: 2)
                        .fill(isDragging ? AppColorTokens.accentCyan : AppColorTokens.faderThumb)
                        .overlay(
                            RoundedRectangle(cornerRadius: 2)
                                .stroke(isDragging ? AppColorTokens.accentCyan : AppColorTokens.faderThumbBorder, lineWidth: 1)
                        )
                        .frame(width: thumbWidth, height: 14)
                        .offset(x: thumbX)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    if !isDragging {
                                        isDragging = true
                                        startBalance = balance
                                    }
                                    let deltaX = value.translation.width
                                    let fractionDelta = Float(deltaX / trackWidth) * 2.0
                                    let newBalance = max(-1.0, min(1.0, startBalance + fractionDelta))
                                    self.balance = newBalance
                                    onBalanceChanged(newBalance)
                                }
                                .onEnded { _ in
                                    isDragging = false
                                }
                        )
                        .onTapGesture(count: 2) {
                            self.balance = 0.0
                            onBalanceChanged(0.0)
                        }
                }
            }
            .frame(height: 16)

            // Readout Label (L / C / R)
            Text(panReadout)
                .font(AppTypography.numericReadoutSmall)
                .foregroundColor(AppColorTokens.textSecondary)
        }
    }

    private var panReadout: String {
        if abs(balance) < 0.05 {
            return "Center"
        } else if balance < 0 {
            return String(format: "L %d%%", Int(abs(balance) * 100))
        } else {
            return String(format: "R %d%%", Int(balance * 100))
        }
    }
}
