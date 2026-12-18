import Foundation
import Atomics
import AudioRouterCore
import StreamRouterCore
import StreamRouterCodec
import StreamRouterTransport

/// Wait-free Single Producer Single Consumer (SPSC) circular ring buffer conduit
/// connecting CoreAudio HAL real-time audio threads directly to network transmission codecs.
public final class AudioToTransmissionConduit: @unchecked Sendable {
    public struct BufferMetrics: Sendable {
        public let capacity: Int
        public let availableRead: Int
        public let availableWrite: Int
        public let highWaterMark: Int
        public let overflowCount: UInt64
    }

    private let capacity: Int
    private let mask: Int
    private let storage: UnsafeMutablePointer<Float>
    private let writeIndex = ManagedAtomic<UInt64>(0)
    private let readIndex = ManagedAtomic<UInt64>(0)
    private let overflowCounter = ManagedAtomic<UInt64>(0)
    private let highWaterCounter = ManagedAtomic<Int>(0)

    public init(powerOfTwoCapacity: Int = 65536) {
        let cap = (powerOfTwoCapacity > 0 && (powerOfTwoCapacity & (powerOfTwoCapacity - 1)) == 0)
            ? powerOfTwoCapacity
            : 65536
        self.capacity = cap
        self.mask = cap - 1
        self.storage = UnsafeMutablePointer<Float>.allocate(capacity: cap)
        self.storage.initialize(repeating: 0.0, count: cap)
    }

    deinit {
        storage.deallocate()
    }

    /// Real-time producer write: Called directly inside CoreAudio HAL IOProc callback.
    /// Real-Time Safety Guarantee: 0 heap allocations, 0 locks, 0 Obj-C runtime dispatch.
    @inline(__always)
    public func writeAudioSamples(samples: UnsafePointer<Float>, count: Int) -> Bool {
        let currentWrite = writeIndex.load(ordering: .relaxed)
        let currentRead = readIndex.load(ordering: .acquiring)

        let used = Int(currentWrite &- currentRead)
        let availableWrite = capacity - used

        guard count <= availableWrite else {
            overflowCounter.wrappingIncrement(ordering: .relaxed)
            return false
        }

        // Copy samples into circular buffer with wrap-around handling
        let writeOffset = Int(currentWrite) & mask
        let firstChunk = min(count, capacity - writeOffset)
        let secondChunk = count - firstChunk

        storage.advanced(by: writeOffset).update(from: samples, count: firstChunk)
        if secondChunk > 0 {
            storage.update(from: samples.advanced(by: firstChunk), count: secondChunk)
        }

        writeIndex.wrappingIncrement(by: UInt64(count), ordering: .releasing)

        // Update high-water mark lock-free
        let newUsed = used + count
        let oldHighWater = highWaterCounter.load(ordering: .relaxed)
        if newUsed > oldHighWater {
            highWaterCounter.store(newUsed, ordering: .relaxed)
        }

        return true
    }

    /// Consumer read: Called on network packetizer / compression worker thread.
    /// Reads available samples out into destination memory.
    public func readAudioSamples(destination: UnsafeMutablePointer<Float>, maxCount: Int) -> Int {
        let currentWrite = writeIndex.load(ordering: .acquiring)
        let currentRead = readIndex.load(ordering: .relaxed)

        let availableRead = min(maxCount, Int(currentWrite &- currentRead))
        guard availableRead > 0 else { return 0 }

        let readOffset = Int(currentRead) & mask
        let firstChunk = min(availableRead, capacity - readOffset)
        let secondChunk = availableRead - firstChunk

        destination.update(from: storage.advanced(by: readOffset), count: firstChunk)
        if secondChunk > 0 {
            destination.advanced(by: firstChunk).update(from: storage, count: secondChunk)
        }

        readIndex.wrappingIncrement(by: UInt64(availableRead), ordering: .releasing)
        return availableRead
    }

    /// Retrieves active diagnostics for the real-time SPSC conduit.
    public var metrics: BufferMetrics {
        let currentWrite = writeIndex.load(ordering: .relaxed)
        let currentRead = readIndex.load(ordering: .relaxed)
        let used = Int(currentWrite &- currentRead)
        let availableWrite = capacity - used
        let highWater = highWaterCounter.load(ordering: .relaxed)
        let overflows = overflowCounter.load(ordering: .relaxed)

        return BufferMetrics(
            capacity: capacity,
            availableRead: used,
            availableWrite: availableWrite,
            highWaterMark: highWater,
            overflowCount: overflows
        )
    }

    /// Resets the ring buffer state.
    public func reset() {
        writeIndex.store(0, ordering: .relaxed)
        readIndex.store(0, ordering: .relaxed)
        highWaterCounter.store(0, ordering: .relaxed)
        overflowCounter.store(0, ordering: .relaxed)
    }
}
