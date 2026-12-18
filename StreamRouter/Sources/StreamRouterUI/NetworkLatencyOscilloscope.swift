import SwiftUI

/// Real-time Canvas oscilloscope plotting round-trip latency (RTT) and jitter variance.
public struct NetworkLatencyOscilloscope: View {
    public let rttHistory: [Double]
    public let jitterHistory: [Double]
    public let maxLatencyMs: Double

    public init(rttHistory: [Double], jitterHistory: [Double], maxLatencyMs: Double = 100.0) {
        self.rttHistory = rttHistory
        self.jitterHistory = jitterHistory
        self.maxLatencyMs = maxLatencyMs
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("NETWORK LATENCY & JITTER")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.secondary)
                Spacer()
                if let lastRTT = rttHistory.last, let lastJitter = jitterHistory.last {
                    Text(String(format: "RTT: %.1f ms | Jitter: %.2f ms", lastRTT, lastJitter))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.green)
                }
            }

            Canvas { context, size in
                let w = size.width
                let h = size.height

                // Draw background grid lines
                var gridPath = Path()
                for i in 1...3 {
                    let y = h * (CGFloat(i) / 4.0)
                    gridPath.move(to: CGPoint(x: 0, y: y))
                    gridPath.addLine(to: CGPoint(x: w, y: y))
                }
                context.stroke(gridPath, with: .color(.gray.opacity(0.2)), lineWidth: 1)

                // Plot RTT Line
                guard rttHistory.count > 1 else { return }
                var rttPath = Path()
                let stepX = w / CGFloat(max(1, rttHistory.count - 1))

                for (index, val) in rttHistory.enumerated() {
                    let clamped = min(maxLatencyMs, max(0.0, val))
                    let normY = 1.0 - (clamped / maxLatencyMs)
                    let pt = CGPoint(x: CGFloat(index) * stepX, y: CGFloat(normY) * h)
                    if index == 0 {
                        rttPath.move(to: pt)
                    } else {
                        rttPath.addLine(to: pt)
                    }
                }
                context.stroke(rttPath, with: .color(.cyan), lineWidth: 2)

                // Plot Jitter Line
                guard jitterHistory.count > 1 else { return }
                var jitterPath = Path()
                let stepJitterX = w / CGFloat(max(1, jitterHistory.count - 1))

                for (index, val) in jitterHistory.enumerated() {
                    let clamped = min(maxLatencyMs, max(0.0, val))
                    let normY = 1.0 - (clamped / maxLatencyMs)
                    let pt = CGPoint(x: CGFloat(index) * stepJitterX, y: CGFloat(normY) * h)
                    if index == 0 {
                        jitterPath.move(to: pt)
                    } else {
                        jitterPath.addLine(to: pt)
                    }
                }
                context.stroke(jitterPath, with: .color(.orange), lineWidth: 1.5)
            }
            .frame(height: 70)
            .background(Color.black.opacity(0.4))
            .cornerRadius(6)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.1), lineWidth: 1))
        }
    }
}
