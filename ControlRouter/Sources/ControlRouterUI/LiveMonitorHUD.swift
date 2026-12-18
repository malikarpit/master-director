import SwiftUI
import ControlRouterCore

/// Real-time oscilloscope HUD graphing raw sensor input against conditioned modulation values.
public struct LiveMonitorHUD: View {
    public var lastPortId: ControlPortID?
    public var lastRawValue: Float
    public var lastConditionedValue: Float
    public var eventRateHz: Double

    public init(
        lastPortId: ControlPortID? = nil,
        lastRawValue: Float = 0.0,
        lastConditionedValue: Float = 0.0,
        eventRateHz: Double = 0.0
    ) {
        self.lastPortId = lastPortId
        self.lastRawValue = lastRawValue
        self.lastConditionedValue = lastConditionedValue
        self.eventRateHz = eventRateHz
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("REAL-TIME SIGNAL TELEMETRY")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                Spacer()
                Text(String(format: "%.1f HZ", eventRateHz))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.green)
            }

            // Dual Level Gauges
            HStack(spacing: 16) {
                // Raw Inbound Value
                VStack(alignment: .leading, spacing: 4) {
                    Text("RAW INPUT")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundColor(.gray)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.1))
                            Rectangle()
                                .fill(Color.orange)
                                .frame(width: geo.size.width * CGFloat(min(1.0, max(0.0, lastRawValue))))
                        }
                    }
                    .frame(height: 8)
                    .clipShape(Capsule())
                    Text(String(format: "%.3f", lastRawValue))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.orange)
                }

                // Conditioned Output Value
                VStack(alignment: .leading, spacing: 4) {
                    Text("CONDITIONED")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundColor(.gray)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.1))
                            Rectangle()
                                .fill(Color.cyan)
                                .frame(width: geo.size.width * CGFloat(min(1.0, max(0.0, lastConditionedValue))))
                        }
                    }
                    .frame(height: 8)
                    .clipShape(Capsule())
                    Text(String(format: "%.3f", lastConditionedValue))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.cyan)
                }
            }

            if let port = lastPortId {
                Text("ACTIVE SOURCE: \(port.rawValue)")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.6))
            }
        }
        .padding(12)
        .background(Color.black.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
