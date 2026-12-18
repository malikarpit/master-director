import Foundation
import StreamRouterCore

/// IEEE 1588-2008 Precision Time Protocol (PTPv2) Clock Servo with Proportional-Integral (PI) control.
/// Maps hardware Mach absolute time to sub-microsecond synchronized network studio time.
public final class PTPMasterClock: @unchecked Sendable {
    public struct ServoParameters: Sendable {
        public let kp: Double // Proportional gain (e.g. 0.05)
        public let ki: Double // Integral gain (e.g. 0.001)

        public init(kp: Double = 0.05, ki: Double = 0.001) {
            self.kp = kp
            self.ki = ki
        }
    }

    private let params: ServoParameters
    private let lock = NSLock()
    private var phaseErrorIntegral: Double = 0.0
    private var frequencyAdjustmentPPM: Double = 0.0
    private var grandmasterClockID: String
    private var timeOffsetSeconds: Double = 0.0

    public init(params: ServoParameters = ServoParameters(), grandmasterClockID: String = "00-1B-21-FF-FE-00-00-00") {
        self.params = params
        self.grandmasterClockID = grandmasterClockID
    }

    /// Feeds PTP 4-timestamp exchange into the PI clock servo:
    /// - t1: Master send timestamp of Sync packet
    /// - t2: Slave receive timestamp of Sync packet
    /// - t3: Slave send timestamp of Delay_Req packet
    /// - t4: Master receive timestamp of Delay_Req packet
    public func updateServo(t1: Double, t2: Double, t3: Double, t4: Double) -> Double {
        lock.lock()
        defer { lock.unlock() }

        // One-way delay: d = ((t2 - t1) + (t4 - t3)) / 2
        // Phase offset: theta = ((t2 - t1) - (t4 - t3)) / 2
        let theta = ((t2 - t1) - (t4 - t3)) / 2.0

        // PI Servo Loop:
        // f_adj = Kp * theta + Ki * sum(theta)
        phaseErrorIntegral += theta
        frequencyAdjustmentPPM = (params.kp * theta) + (params.ki * phaseErrorIntegral)
        timeOffsetSeconds += theta

        return theta
    }

    /// Converts local monotonic timestamp to synchronized PTP studio timestamp.
    public func synchronizedTimestamp(localTimeSeconds: Double) -> Double {
        lock.lock()
        defer { lock.unlock() }
        let adjustedDrift = localTimeSeconds * (frequencyAdjustmentPPM / 1_000_000.0)
        return localTimeSeconds + timeOffsetSeconds + adjustedDrift
    }

    public var currentOffsetSeconds: Double {
        lock.lock()
        defer { lock.unlock() }
        return timeOffsetSeconds
    }

    public var currentFrequencyAdjustmentPPM: Double {
        lock.lock()
        defer { lock.unlock() }
        return frequencyAdjustmentPPM
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        phaseErrorIntegral = 0.0
        frequencyAdjustmentPPM = 0.0
        timeOffsetSeconds = 0.0
    }
}
