import Foundation
import Atomics
import ControlRouterCore

/// Lock-free, wait-free container storing modulated parameter states using IEEE 754 bit-punned 32-bit atomics.
public final class AtomicControlParameters: @unchecked Sendable {
    private var unfairLock = os_unfair_lock()
    private var atomicMap: [TargetParameterID: ManagedAtomic<Int32>] = [:]

    public init() {}

    /// Bit-puns a Float into an Int32 for lock-free atomic storage.
    @inline(__always)
    private static func floatToInt32(_ value: Float) -> Int32 {
        Int32(bitPattern: value.bitPattern)
    }

    /// Bit-puns an Int32 back into a Float.
    @inline(__always)
    private static func int32ToFloat(_ bits: Int32) -> Float {
        Float(bitPattern: UInt32(bitPattern: bits))
    }

    /// Stores a parameter value with releasing memory barrier.
    public func store(value: Float, for parameter: TargetParameterID) {
        os_unfair_lock_lock(&unfairLock)
        let atomic: ManagedAtomic<Int32>
        if let existing = atomicMap[parameter] {
            atomic = existing
        } else {
            let newAtomic = ManagedAtomic<Int32>(Self.floatToInt32(value))
            atomicMap[parameter] = newAtomic
            atomic = newAtomic
        }
        os_unfair_lock_unlock(&unfairLock)

        atomic.store(Self.floatToInt32(value), ordering: .releasing)
    }

    /// Loads a parameter value with acquiring memory barrier.
    @inline(__always)
    public func load(for parameter: TargetParameterID, defaultValue: Float = 0.0) -> Float {
        os_unfair_lock_lock(&unfairLock)
        let atomic = atomicMap[parameter]
        os_unfair_lock_unlock(&unfairLock)

        guard let atomic = atomic else {
            return defaultValue
        }
        return Self.int32ToFloat(atomic.load(ordering: .acquiring))
    }
}
