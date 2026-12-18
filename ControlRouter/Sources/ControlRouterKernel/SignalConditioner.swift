import Foundation
import ControlRouterCore

/// Surgical signal conditioning unit executing hysteresis deadband filtering and exponential smoothing.
public final class SignalConditioner: @unchecked Sendable {
    public struct ChannelState: Sendable {
        public var lastRawValue: Float = 0.0
        public var lastFilteredValue: Float = 0.0
        public var isInitialized: Bool = false

        public init() {}
    }

    private let lock = NSLock()
    private var channelStates: [ControlPortID: ChannelState] = [:]

    public init() {}

    /// Resets the internal state for all channels or a specific port.
    public func reset(portId: ControlPortID? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if let id = portId {
            channelStates.removeValue(forKey: id)
        } else {
            channelStates.removeAll()
        }
    }

    /// Evaluates raw input against hysteresis deadband and applies Exponential Moving Average (EMA) smoothing.
    /// Returns `nil` if the change is suppressed by the hysteresis deadband gate.
    public func process(
        raw: Float,
        portId: ControlPortID,
        profile: ConditioningProfile
    ) -> Float? {
        lock.lock()
        var state = channelStates[portId] ?? ChannelState()
        lock.unlock()

        let epsilon = max(0.0, profile.hysteresisThreshold)

        // 1. Boundary Snapping Invariant
        var clampedRaw = raw
        if clampedRaw <= epsilon {
            clampedRaw = 0.0
        } else if clampedRaw >= (1.0 - epsilon) {
            clampedRaw = 1.0
        }

        // 2. Initial state passthrough
        guard state.isInitialized else {
            state.lastRawValue = clampedRaw
            state.lastFilteredValue = clampedRaw
            state.isInitialized = true

            lock.lock()
            channelStates[portId] = state
            lock.unlock()

            return clampedRaw
        }

        // 3. Hysteresis Deadband Gate: |ΔV| >= ε
        let delta = abs(clampedRaw - state.lastRawValue)
        guard delta >= epsilon || clampedRaw == 0.0 || clampedRaw == 1.0 else {
            // Signal fluctuation is within noise threshold — suppress output
            return nil
        }

        // 4. Exponential Moving Average Low-Pass Filter: y[n] = α·x[n] + (1-α)·y[n-1]
        let alpha = max(0.01, min(1.0, profile.smoothingFactor))
        let smoothed = (alpha * clampedRaw) + ((1.0 - alpha) * state.lastFilteredValue)

        state.lastRawValue = clampedRaw
        state.lastFilteredValue = smoothed

        lock.lock()
        channelStates[portId] = state
        lock.unlock()

        return smoothed
    }
}
