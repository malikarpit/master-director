import Foundation
import StreamRouterCore

/// Google Congestion Control (GCC) Kalman-filter rate estimator and dynamic ABR controller.
public final class DynamicBitrateController: @unchecked Sendable {
    public struct Config: Sendable {
        public var minBitrateBps: Int
        public var maxBitrateBps: Int
        public var initialBitrateBps: Int
        public var additiveIncreaseBps: Int
        public var multiplicativeDecreaseFactor: Double
        public var overuseThresholdSeconds: Double
        public var kalmanGain: Double

        public init(
            minBitrateBps: Int = 1_000_000,       // 1.0 Mbps
            maxBitrateBps: Int = 25_000_000,      // 25.0 Mbps
            initialBitrateBps: Int = 6_000_000,   // 6.0 Mbps
            additiveIncreaseBps: Int = 250_000,   // +250 kbps
            multiplicativeDecreaseFactor: Double = 0.85,
            overuseThresholdSeconds: Double = 0.0125, // 12.5 ms
            kalmanGain: Double = 0.08
        ) {
            self.minBitrateBps = minBitrateBps
            self.maxBitrateBps = maxBitrateBps
            self.initialBitrateBps = initialBitrateBps
            self.additiveIncreaseBps = additiveIncreaseBps
            self.multiplicativeDecreaseFactor = multiplicativeDecreaseFactor
            self.overuseThresholdSeconds = overuseThresholdSeconds
            self.kalmanGain = kalmanGain
        }
    }

    public enum NetworkState: String, Sendable {
        case normal = "Normal"
        case overuse = "Overuse"
        case underuse = "Underuse"
    }

    public var onBitrateChanged: ((Int, NetworkState) -> Void)?

    private let config: Config
    private let lock = NSLock()

    private var currentBitrateBps: Int
    private var trendlineSlope: Double = 0.0
    private var lastSendTime: Double = 0.0
    private var lastRecvTime: Double = 0.0
    private var currentState: NetworkState = .normal

    public init(config: Config = Config()) {
        self.config = config
        self.currentBitrateBps = config.initialBitrateBps
    }

    /// Gets the current computed transmission bitrate in bits per second.
    public var currentBitrate: Int {
        lock.lock()
        defer { lock.unlock() }
        return currentBitrateBps
    }

    /// Feeds packet transit telemetry into the Kalman delay filter.
    /// - Parameters:
    ///   - sendTimeSeconds: Sender timestamp $T_i$
    ///   - recvTimeSeconds: Receiver timestamp $t_i$
    ///   - packetLossRatio: Packet loss ratio in range [0.0, 1.0]
    public func feedTelemetry(sendTimeSeconds: Double, recvTimeSeconds: Double, packetLossRatio: Double) {
        lock.lock()
        defer { lock.unlock() }

        guard lastSendTime > 0, lastRecvTime > 0 else {
            lastSendTime = sendTimeSeconds
            lastRecvTime = recvTimeSeconds
            return
        }

        // Delay gradient calculation:
        // d_i = (t_i - t_{i-1}) - (T_i - T_{i-1})
        let deltaT = sendTimeSeconds - lastSendTime
        let deltat = recvTimeSeconds - lastRecvTime
        let delayGradient = deltat - deltaT

        // Update Kalman trendline slope estimate:
        // m_i = m_{i-1} + K_i * (d_i - m_{i-1})
        trendlineSlope += config.kalmanGain * (delayGradient - trendlineSlope)

        lastSendTime = sendTimeSeconds
        lastRecvTime = recvTimeSeconds

        // Classify network state and adjust rate
        let gamma = config.overuseThresholdSeconds
        let previousBitrate = currentBitrateBps

        if packetLossRatio > 0.10 {
            // High packet loss: immediate multiplicative backoff
            currentState = .overuse
            let lossFactor = max(0.5, 1.0 - (packetLossRatio * 0.5))
            currentBitrateBps = Int(Double(currentBitrateBps) * lossFactor)
        } else if trendlineSlope > gamma {
            // Delay queue buildup detected before packet drop
            currentState = .overuse
            currentBitrateBps = Int(Double(currentBitrateBps) * config.multiplicativeDecreaseFactor)
        } else if trendlineSlope < -gamma {
            currentState = .underuse
            currentBitrateBps += config.additiveIncreaseBps
        } else {
            currentState = .normal
            currentBitrateBps += config.additiveIncreaseBps
        }

        // Clamp to allowed operating envelope
        currentBitrateBps = max(config.minBitrateBps, min(config.maxBitrateBps, currentBitrateBps))

        if currentBitrateBps != previousBitrate {
            let updatedRate = currentBitrateBps
            let state = currentState
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.onBitrateChanged?(updatedRate, state)
            }
        }
    }

    /// Resets the internal Kalman filter state to initial conditions.
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        currentBitrateBps = config.initialBitrateBps
        trendlineSlope = 0.0
        lastSendTime = 0.0
        lastRecvTime = 0.0
        currentState = .normal
    }
}
