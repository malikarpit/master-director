import Foundation
import ControlRouterCore

/// Integrates endless relative rotary encoder ticks into absolute bounded values with dynamic velocity acceleration.
public final class RotaryEncoderIntegrator: @unchecked Sendable {
    public struct EncoderState: Sendable {
        public var currentPosition: Float = 0.5
        public var lastTickTimestamp: TimeInterval = 0.0

        public init(currentPosition: Float = 0.5) {
            self.currentPosition = currentPosition
        }
    }

    private let lock = NSLock()
    private var states: [ControlPortID: EncoderState] = [:]

    public init() {}

    /// Resets integrated position for a specific encoder or all encoders.
    public func reset(portId: ControlPortID? = nil, initialPosition: Float = 0.5) {
        lock.lock()
        defer { lock.unlock() }
        if let id = portId {
            states[id] = EncoderState(currentPosition: initialPosition)
        } else {
            states.removeAll()
        }
    }

    /// Integrates an incoming relative quadrature tick delta using the non-linear angular velocity acceleration law:
    /// Δv = sgn(Δθ) · |Δθ| · baseStep · [1.0 + α · (ω / ω_threshold)^β]
    public func integrate(
        ticks: Int,
        portId: ControlPortID,
        profile: ConditioningProfile,
        timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Float {
        lock.lock()
        var state = states[portId] ?? EncoderState()
        lock.unlock()

        guard ticks != 0 else { return state.currentPosition }

        let dt = max(0.001, timestamp - state.lastTickTimestamp)
        state.lastTickTimestamp = timestamp

        // Angular Velocity ω = |ticks| / dt (ticks per second)
        let absTicks = abs(ticks)
        let omega = Double(absTicks) / dt

        // Base step size (0.01 = 100 ticks per full revolution without acceleration)
        let baseStep: Double = 0.01

        // Dynamic Non-Linear Acceleration Law
        let omegaThreshold: Double = 10.0 // Ticks/sec threshold for 1:1 linear precision
        let alpha = Double(max(0.0, profile.encoderAcceleration))
        let beta = Double(max(1.0, profile.encoderExponent))

        let accelerationFactor: Double
        if omega > omegaThreshold {
            let ratio = omega / omegaThreshold
            accelerationFactor = 1.0 + (alpha * pow(ratio, beta))
        } else {
            accelerationFactor = 1.0
        }

        let direction = ticks > 0 ? 1.0 : -1.0
        let deltaV = direction * Double(absTicks) * baseStep * accelerationFactor

        // Clamp within [outputMin, outputMax]
        let minBound = Double(profile.outputMin)
        let maxBound = Double(profile.outputMax)
        let newPosition = max(minBound, min(maxBound, Double(state.currentPosition) + deltaV))

        state.currentPosition = Float(newPosition)

        lock.lock()
        states[portId] = state
        lock.unlock()

        return state.currentPosition
    }
}
