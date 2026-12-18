import SwiftUI
import ControlRouterCore
import ControlRouterKernel

/// Interactive visual curve editor allowing users to inspect and sculpt mathematical response curves.
public struct BallisticsCurveEditor: View {
    @Binding public var profile: ConditioningProfile

    public init(profile: Binding<ConditioningProfile>) {
        self._profile = profile
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("BALLISTICS RESPONSE CURVE")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundColor(.white)

            // 2D Curve Graph Canvas
            GeometryReader { geo in
                ZStack {
                    // Background Grid Lines
                    gridBackground(size: geo.size)

                    // Active Evaluated Transfer Curve
                    Path { path in
                        let steps = 64
                        for i in 0...steps {
                            let normX = Float(i) / Float(steps)
                            let normY = BallisticsEngine.evaluate(input: normX, profile: profile)
                            let screenX = CGFloat(normX) * geo.size.width
                            let screenY = geo.size.height * CGFloat(1.0 - normY) // Invert Y for screen coordinates

                            if i == 0 {
                                path.move(to: CGPoint(x: screenX, y: screenY))
                            } else {
                                path.addLine(to: CGPoint(x: screenX, y: screenY))
                            }
                        }
                    }
                    .stroke(
                        LinearGradient(colors: [.cyan, .green], startPoint: .leading, endPoint: .trailing),
                        lineWidth: 2.5
                    )
                }
            }
            .frame(height: 160)
            .background(Color.black.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            // Curve Type Selector
            Picker("Curve Type", selection: $profile.curve) {
                Text("Linear").tag(CurveType.linear)
                Text("Audio Log (dB)").tag(CurveType.audioLogarithmic)
                Text("Exponential").tag(CurveType.exponential(gamma: 2.0))
                Text("Sigmoid").tag(CurveType.sigmoid(steepness: 8.0))
            }
            .pickerStyle(.segmented)

            // Deadband & Smoothing Sliders
            VStack(spacing: 8) {
                HStack {
                    Text("Jitter Hysteresis Deadband:")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.gray)
                    Spacer()
                    Text(String(format: "±%.1f%%", profile.hysteresisThreshold * 100))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.yellow)
                }
                Slider(value: $profile.hysteresisThreshold, in: 0.0...0.03, step: 0.001)

                HStack {
                    Text("EMA Smoothing Factor:")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.gray)
                    Spacer()
                    Text(String(format: "%.2f", profile.smoothingFactor))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.green)
                }
                Slider(value: $profile.smoothingFactor, in: 0.05...1.0, step: 0.05)
            }
        }
        .padding()
        .background(Color.black.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func gridBackground(size: CGSize) -> some View {
        Path { path in
            // 4x4 Grid
            for i in 1...3 {
                let x = size.width * (CGFloat(i) / 4.0)
                let y = size.height * (CGFloat(i) / 4.0)
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
        }
        .stroke(Color.white.opacity(0.1), lineWidth: 1)
    }
}
