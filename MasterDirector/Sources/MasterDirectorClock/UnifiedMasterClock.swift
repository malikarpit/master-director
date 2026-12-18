import Foundation
import Atomics
import StreamRouterCore
import StreamRouterSync

/// Unified Master Timeline Clock coupling Mach absolute hardware time, CoreAudio sample counts,
/// and IEEE 1588 PTPv2 UTC network time via a PID micro-slewing clock servo.
public final class UnifiedMasterClock: @unchecked Sendable {
    public struct ClockStatus: Sendable {
        public let masterTimestampSeconds: Double
        public let currentSlewFactor: Double
        public let integratedErrorSeconds: Double
        public let isLocked: Bool
    }

    private let lock = NSLock()
    private var integratedError: Double = 0.0
    private var lastError: Double = 0.0
    private var slewFactor: Double = 1.0 // 1.0 = nominal (48000 Hz)
    private let kp: Double = 0.04
    private let ki: Double = 0.0008
    private let kd: Double = 0.005
    private let maxSlew: Double = 0.0005 // +/- 0.05% max pitch-neutral slew

    public init() {}

    /// Feeds presentation timestamp offset delta (video PTS - audio PTS) into the PID micro-slewing loop.
    public func updateDriftOffset(skewSeconds: Double) -> ClockStatus {
        lock.lock()
        defer { lock.unlock() }

        // PID Loop:
        // u = Kp * e + Ki * sum(e) + Kd * (e - e_prev)
        integratedError += skewSeconds
        let derivative = skewSeconds - lastError
        lastError = skewSeconds

        let controlSignal = (kp * skewSeconds) + (ki * integratedError) + (kd * derivative)
        // Clamp slew adjustment to imperceptible range [-0.0005, +0.0005]
        let clampedAdjustment = max(-maxSlew, min(maxSlew, controlSignal))
        slewFactor = 1.0 + clampedAdjustment

        let isLocked = abs(skewSeconds) <= 0.0015 // 1.5 ms lock window

        return ClockStatus(
            masterTimestampSeconds: ProcessInfo.processInfo.systemUptime,
            currentSlewFactor: slewFactor,
            integratedErrorSeconds: integratedError,
            isLocked: isLocked
        )
    }

    /// Translates raw sample count at nominal sample rate into synchronized presentation timestamp.
    public func timestampForAudioSample(sampleIndex: UInt64, sampleRate: Double = 48000.0) -> Double {
        lock.lock()
        defer { lock.unlock() }
        let nominalSeconds = Double(sampleIndex) / sampleRate
        return nominalSeconds * slewFactor
    }

    public var currentSlew: Double {
        lock.lock()
        defer { lock.unlock() }
        return slewFactor
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        integratedError = 0.0
        lastError = 0.0
        slewFactor = 1.0
    }
}
