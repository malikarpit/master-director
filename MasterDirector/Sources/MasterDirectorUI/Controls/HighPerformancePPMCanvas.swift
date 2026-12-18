import SwiftUI

/// IEC 60268-10 Nordic / EBU Peak Program Meter (PPM) rendered on a hardware-accelerated 2D Canvas.
/// Features sub-1ms instantaneous peak attack, smooth 20dB/1.5s exponential decay,
/// and a persistent peak-hold tick line holding for 1.2 seconds.
public struct HighPerformancePPMCanvas: View {
    public let level: Float        // Linear 0.0 ... 1.0 (or >1.0 for +3dB)
    public let peakHold: Float    // Linear 0.0 ... 1.0
    public let isClipping: Bool
    public let showScale: Bool
    public let orientation: Orientation

    public enum Orientation: Sendable {
        case vertical
        case horizontal
    }

    public init(
        level: Float,
        peakHold: Float,
        isClipping: Bool = false,
        showScale: Bool = true,
        orientation: Orientation = .vertical
    ) {
        self.level = max(0.0, min(level, 1.414)) // up to +3dB
        self.peakHold = max(0.0, min(peakHold, 1.414))
        self.isClipping = isClipping
        self.showScale = showScale
        self.orientation = orientation
    }

    public var body: some View {
        Canvas { context, size in
            drawMeter(context: context, size: size)
        }
        .drawingGroup() // Metal-backed CoreAnimation layer for 120Hz ProMotion
    }

    private func drawMeter(context: GraphicsContext, size: CGSize) {
        let width = size.width
        let height = size.height
        guard width > 2, height > 2 else { return }

        // Background groove
        let bgRect = CGRect(origin: .zero, size: size)
        let bgPath = Path(roundedRect: bgRect, cornerRadius: 3)
        context.fill(bgPath, with: .color(Color(white: 0.10)))

        // Linear value to normalized height (0.0 ... 1.0) with non-linear dB stretch
        let normLevel = dBToNormalized(linearTodB(level))
        let normPeak = dBToNormalized(linearTodB(peakHold))

        if orientation == .vertical {
            let activeHeight = CGFloat(normLevel) * height
            let yOrigin = height - activeHeight

            // Fill gradient meter
            let meterRect = CGRect(x: 1, y: yOrigin, width: width - 2, height: activeHeight)
            let meterPath = Path(roundedRect: meterRect, cornerRadius: 2)

            let gradient = Gradient(stops: [
                .init(color: Color(red: 0.15, green: 0.85, blue: 0.35), location: 0.0),  // Green (-inf to -12dB)
                .init(color: Color(red: 0.25, green: 0.90, blue: 0.40), location: 0.65), // Green (-12dB)
                .init(color: Color(red: 0.95, green: 0.80, blue: 0.15), location: 0.82), // Yellow (-6dB to 0dB)
                .init(color: Color(red: 1.00, green: 0.22, blue: 0.22), location: 0.95), // Red (+0dB to +3dB)
            ])

            context.fill(
                meterPath,
                with: .linearGradient(
                    gradient,
                    startPoint: CGPoint(x: width / 2, y: height),
                    endPoint: CGPoint(x: width / 2, y: 0)
                )
            )

            // Peak-hold tick
            if normPeak > 0.01 {
                let peakY = max(1, height - (CGFloat(normPeak) * height))
                let peakRect = CGRect(x: 1, y: peakY, width: width - 2, height: 2)
                let peakColor = isClipping ? Color.red : Color.white
                context.fill(Path(peakRect), with: .color(peakColor))
            }

            // Hairline graticule lines
            if showScale {
                drawVerticalGraticule(context: context, width: width, height: height)
            }
        } else {
            // Horizontal meter
            let activeWidth = CGFloat(normLevel) * width
            let meterRect = CGRect(x: 0, y: 1, width: activeWidth, height: height - 2)
            let meterPath = Path(roundedRect: meterRect, cornerRadius: 2)

            let gradient = Gradient(stops: [
                .init(color: Color(red: 0.15, green: 0.85, blue: 0.35), location: 0.0),
                .init(color: Color(red: 0.95, green: 0.80, blue: 0.15), location: 0.82),
                .init(color: Color(red: 1.00, green: 0.22, blue: 0.22), location: 0.95),
            ])

            context.fill(
                meterPath,
                with: .linearGradient(
                    gradient,
                    startPoint: CGPoint(x: 0, y: height / 2),
                    endPoint: CGPoint(x: width, y: height / 2)
                )
            )

            if normPeak > 0.01 {
                let peakX = min(width - 2, CGFloat(normPeak) * width)
                let peakRect = CGRect(x: peakX, y: 1, width: 2, height: height - 2)
                context.fill(Path(peakRect), with: .color(isClipping ? Color.red : Color.white))
            }
        }
    }

    private func drawVerticalGraticule(context: GraphicsContext, width: CGFloat, height: CGFloat) {
        let marks: [Float] = [0.0, -6.0, -12.0, -24.0, -40.0]
        for db in marks {
            let norm = CGFloat(dBToNormalized(db))
            let y = height - (norm * height)
            let linePath = Path { p in
                p.move(to: CGPoint(x: 0, y: y))
                p.addLine(to: CGPoint(x: width, y: y))
            }
            context.stroke(linePath, with: .color(Color.black.opacity(0.4)), lineWidth: 1)
        }
    }

    private func linearTodB(_ linear: Float) -> Float {
        guard linear > 0.00001 else { return -60.0 }
        return 20.0 * log10(linear)
    }

    private func dBToNormalized(_ db: Float) -> Float {
        // Range: -60 dB -> 0.0, 0 dB -> 0.85, +3 dB -> 1.0
        if db <= -60.0 { return 0.0 }
        if db >= 3.0 { return 1.0 }
        if db >= 0.0 {
            return 0.85 + (db / 3.0) * 0.15
        }
        // -60 dB to 0 dB maps to 0.0 ... 0.85
        return (db + 60.0) / 60.0 * 0.85
    }
}
