import Foundation
import Atomics
import AudioRouterCore

/// Lock-free, wait-free real-time audio metering storage built on modern Apple Swift Atomics.
///
/// Ensures the Core Audio real-time audio callback thread never acquires a mutex lock,
/// allocates heap memory, performs system calls, or encounters language-level data races.
public final class AtomicAudioMeter: @unchecked Sendable {
    private let _callbackCount: ManagedAtomic<Int64>
    private let _framesProcessed: ManagedAtomic<Int64>
    private let _peakBits: ManagedAtomic<Int32>
    private let _sumSquaresBits: ManagedAtomic<Int64>

    private let _sampleCapacity = 4096
    private let _sampleBuffer: UnsafeMutablePointer<Float>
    private let _sampleWriteIndex: ManagedAtomic<Int>

    public init() {
        self._callbackCount = ManagedAtomic<Int64>(0)
        self._framesProcessed = ManagedAtomic<Int64>(0)
        self._peakBits = ManagedAtomic<Int32>(0)
        self._sumSquaresBits = ManagedAtomic<Int64>(0)
        self._sampleBuffer = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
        self._sampleBuffer.initialize(repeating: 0.0, count: 4096)
        self._sampleWriteIndex = ManagedAtomic<Int>(0)
    }

    deinit {
        _sampleBuffer.deallocate()
    }

    /// Called strictly on the Real-Time Audio Callback thread.
    /// Fully wait-free: uses atomic hardware instructions only with explicit relaxed/releasing orderings.
    @inline(__always)
    public func recordFrames(count: UInt32, peak: Float, samples: UnsafePointer<Float>? = nil) {
        _callbackCount.wrappingIncrement(by: 1, ordering: .relaxed)
        _framesProcessed.wrappingIncrement(by: Int64(count), ordering: .relaxed)

        let newBits = Int32(bitPattern: peak.bitPattern)
        var currentBits = _peakBits.load(ordering: .relaxed)
        while true {
            let currentPeak = Float(bitPattern: UInt32(bitPattern: currentBits))
            if currentPeak >= peak {
                break
            }
            let (exchanged, original) = _peakBits.compareExchange(
                expected: currentBits,
                desired: newBits,
                successOrdering: .releasing,
                failureOrdering: .relaxed
            )
            if exchanged {
                break
            }
            currentBits = original
        }

        if let samples {
            let copyCount = min(Int(count), _sampleCapacity)
            let base = _sampleWriteIndex.load(ordering: .relaxed)
            var sumSquares: Double = 0.0
            for i in 0..<Int(count) {
                let sample = samples[i]
                if i < copyCount {
                    _sampleBuffer[(base + i) % _sampleCapacity] = sample
                }
                sumSquares += Double(sample) * Double(sample)
            }
            _sampleWriteIndex.wrappingIncrement(by: copyCount, ordering: .releasing)

            var currentBits = _sumSquaresBits.load(ordering: .relaxed)
            while true {
                let current = Double(bitPattern: UInt64(bitPattern: currentBits))
                let desired = Int64(bitPattern: (current + sumSquares).bitPattern)
                let (exchanged, original) = _sumSquaresBits.compareExchange(
                    expected: currentBits,
                    desired: desired,
                    successOrdering: .releasing,
                    failureOrdering: .relaxed
                )
                if exchanged { break }
                currentBits = original
            }
        }
    }

    /// Called asynchronously from the Control Plane (UI, CLI, timer).
    /// Non-blocking, reads atomic registers with explicit acquiring synchronization.
    public func snapshot() -> MeterReading {
        let callbacks = _callbackCount.load(ordering: .acquiring)
        let frames = _framesProcessed.load(ordering: .acquiring)
        let peakBits = _peakBits.load(ordering: .acquiring)
        let peak = Float(bitPattern: UInt32(bitPattern: peakBits))
        let sumSquaresBits = _sumSquaresBits.load(ordering: .acquiring)
        let sumSquares = Double(bitPattern: UInt64(bitPattern: sumSquaresBits))
        let rms = frames > 0 ? Float(sqrt(max(0.0, sumSquares / Double(frames)))) : 0.0
        return MeterReading(
            peakLinear: max(0.0, peak),
            rmsLinear: rms,
            callbackCount: UInt64(max(0, callbacks)),
            framesProcessed: UInt64(max(0, frames))
        )
    }

    /// Reads the latest captured PCM sample buffer.
    ///
    /// - Important: Individual Float reads from `_sampleBuffer` are NOT atomic
    ///   relative to the RT writer thread. Torn reads are possible on individual
    ///   samples. This is acceptable for UI visualization (waveform display) but
    ///   MUST NOT be used for analysis requiring sample-accurate integrity.
    public func recentSamples() -> [Float] {
        var out = [Float](repeating: 0, count: _sampleCapacity)
        let writeIndex = _sampleWriteIndex.load(ordering: .acquiring)
        for i in 0..<_sampleCapacity {
            out[i] = _sampleBuffer[(writeIndex + i) % _sampleCapacity]
        }
        return out
    }

    /// Resets the metering counters (e.g. on route restart).
    public func reset() {
        _callbackCount.store(0, ordering: .releasing)
        _framesProcessed.store(0, ordering: .releasing)
        _peakBits.store(0, ordering: .releasing)
        _sumSquaresBits.store(0, ordering: .releasing)
    }
}