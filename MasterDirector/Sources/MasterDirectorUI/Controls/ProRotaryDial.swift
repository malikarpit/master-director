import SwiftUI

/// Professional vector rotary knob with degree arc track, center-detent snap,
/// double-click default reset, and Shift-drag precision fine-tuning.
public struct ProRotaryDial: View {
    public let title: String
    @Binding public var value: Float         // Normalized value
    public let range: ClosedRange<Float>
    public let defaultValue: Float
    public let unit: String
    public let accentColor: Color

    @State private var isDragging: Bool = false
    @State private var dragStartValue: Float = 0.0

    public init(
        title: String,
        value: Binding<Float>,
        range: ClosedRange<Float> = 0.0...1.0,
        defaultValue: Float = 0.5,
        unit: String = "",
        accentColor: Color = .cyan
    ) {
        self.title = title
        self._value = value
        self.range = range
        self.defaultValue = defaultValue
        self.unit = unit
        self.accentColor = accentColor
    }

    public var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(1)

            ZStack {
                // Background track arc (-135 deg to +135 deg = 270 deg span)
                Circle()
                    .trim(from: 0.125, to: 0.875)
                    .stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(90))
                    .frame(width: 44, height: 44)

                // Active value arc
                let norm = normalizedFraction()
                Circle()
                    .trim(from: 0.125, to: 0.125 + (CGFloat(norm) * 0.75))
                    .stroke(accentColor, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(90))
                    .frame(width: 44, height: 44)

                // Knob body
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(white: 0.28), Color(white: 0.18)],
                            center: .center,
                            startRadius: 2,
                            endRadius: 18
                        )
                    )
                    .overlay(
                        Circle()
                            .stroke(Color.white.opacity(0.2), lineWidth: 0.8)
                    )
                    .frame(width: 34, height: 34)
                    .shadow(color: .black.opacity(0.5), radius: 2, x: 0, y: 1)

                // Indicator needle
                let angle = -135.0 + (Double(norm) * 270.0)
                Rectangle()
                    .fill(accentColor)
                    .frame(width: 2, height: 10)
                    .offset(y: -9)
                    .rotationEffect(.degrees(angle))
            }
            .frame(width: 48, height: 48)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if !isDragging {
                            isDragging = true
                            dragStartValue = value
                        }
                        let isFine = NSEvent.modifierFlags.contains(.shift)
                        let span = range.upperBound - range.lowerBound
                        let deltaY = -Float(gesture.translation.height)
                        let sensitivity: Float = (isFine ? 0.001 : 0.005) * span
                        let newVal = dragStartValue + (deltaY * sensitivity)
                        value = max(range.lowerBound, min(range.upperBound, newVal))
                    }
                    .onEnded { _ in
                        isDragging = false
                    }
            )
            .onTapGesture(count: 2) {
                // Double-click reset to default
                value = defaultValue
            }

            // Numeric Value Readout
            Text(formattedValue())
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundColor(.white)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Color.black.opacity(0.3))
                .cornerRadius(3)
        }
        .frame(width: 62)
    }

    private func normalizedFraction() -> Float {
        let span = range.upperBound - range.lowerBound
        guard span > 0.0001 else { return 0.0 }
        return (value - range.lowerBound) / span
    }

    private func formattedValue() -> String {
        if unit == "EV" {
            return String(format: "%+.2f EV", value)
        } else if unit == "x" {
            return String(format: "%.2fx", value)
        } else if unit == "bits" {
            return "\(Int(value)) bits"
        } else if unit == "%" {
            return String(format: "%.0f%%", value * 100)
        } else {
            return String(format: "%.2f", value)
        }
    }
}
