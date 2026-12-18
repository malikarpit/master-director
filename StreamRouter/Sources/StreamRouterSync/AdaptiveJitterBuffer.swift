import Foundation
import StreamRouterCore

/// RFC 3550 compliant adaptive jitter buffer with statistical packet reordering and variance smoothing.
public final class AdaptiveJitterBuffer: @unchecked Sendable {
    public struct BufferedPacket: Sendable {
        public let sequenceNumber: UInt32
        public let sendTimestamp: Double
        public let arrivalTimestamp: Double
        public let payload: Data
    }

    public struct Statistics: Sendable {
        public let jitterSeconds: Double
        public let targetDelaySeconds: Double
        public let queuedPacketsCount: Int
        public let droppedLatePacketsCount: Int
    }

    private let lock = NSLock()
    private var buffer: [BufferedPacket] = []
    private var lastSequenceNumber: UInt32?
    private var lastSendTime: Double = 0.0
    private var lastArrivalTime: Double = 0.0
    private var estimatedJitter: Double = 0.0
    private var droppedLateCount: Int = 0
    private let minDelay: Double
    private let maxDelay: Double

    public init(minDelaySeconds: Double = 0.020, maxDelaySeconds: Double = 0.500) {
        self.minDelay = minDelaySeconds
        self.maxDelay = maxDelaySeconds
    }

    /// Pushes an incoming UDP packet into the reordering queue and updates RFC 3550 jitter variance.
    public func pushPacket(sequenceNumber: UInt32, sendTimestamp: Double, arrivalTimestamp: Double, payload: Data) {
        lock.lock()
        defer { lock.unlock() }

        // Drop duplicate or already-played packets
        if let lastSeq = lastSequenceNumber {
            let diff = Int32(bitPattern: sequenceNumber &- lastSeq)
            if diff <= 0 {
                droppedLateCount += 1
                return
            }
        }

        // RFC 3550 Inter-arrival jitter calculation:
        // D(i-1, i) = (R_i - R_{i-1}) - (S_i - S_{i-1})
        // J(i) = J(i-1) + (|D(i-1, i)| - J(i-1)) / 16
        if lastArrivalTime > 0 && lastSendTime > 0 {
            let deltaTransit = (arrivalTimestamp - lastArrivalTime) - (sendTimestamp - lastSendTime)
            let absD = abs(deltaTransit)
            estimatedJitter += (absD - estimatedJitter) / 16.0
        }

        lastArrivalTime = arrivalTimestamp
        lastSendTime = sendTimestamp

        let packet = BufferedPacket(
            sequenceNumber: sequenceNumber,
            sendTimestamp: sendTimestamp,
            arrivalTimestamp: arrivalTimestamp,
            payload: payload
        )

        // Insert packet in sequence order (binary search or sort)
        let insertIndex = buffer.firstIndex { $0.sequenceNumber > sequenceNumber } ?? buffer.endIndex
        buffer.insert(packet, at: insertIndex)
    }

    /// Pops the next sequentially ready packet if its jitter delay window has elapsed.
    public func popReadyPacket(currentTime: Double) -> BufferedPacket? {
        lock.lock()
        defer { lock.unlock() }

        guard let first = buffer.first else { return nil }

        let targetDelay = max(minDelay, min(maxDelay, estimatedJitter * 3.0))
        if (currentTime - first.arrivalTimestamp) >= targetDelay || buffer.count > 30 {
            buffer.removeFirst()
            lastSequenceNumber = first.sequenceNumber
            return first
        }

        return nil
    }

    /// Retrieves active jitter buffer diagnostics.
    public var statistics: Statistics {
        lock.lock()
        defer { lock.unlock() }
        let targetDelay = max(minDelay, min(maxDelay, estimatedJitter * 3.0))
        return Statistics(
            jitterSeconds: estimatedJitter,
            targetDelaySeconds: targetDelay,
            queuedPacketsCount: buffer.count,
            droppedLatePacketsCount: droppedLateCount
        )
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        buffer.removeAll()
        lastSequenceNumber = nil
        lastSendTime = 0.0
        lastArrivalTime = 0.0
        estimatedJitter = 0.0
        droppedLateCount = 0
    }
}
