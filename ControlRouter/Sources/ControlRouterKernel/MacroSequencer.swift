import Foundation
import ControlRouterCore

/// Multi-state macro sequencing engine detecting taps, double-taps, long-presses, and timed step execution.
public final class MacroSequencer: @unchecked Sendable {
    public enum GestureType: Sendable, Equatable {
        case singleTap
        case doubleTap
        case longPress
        case chord(buttons: Set<ControlPortID>)
    }

    public struct MacroStep: Sendable {
        public let target: ControlTarget
        public let value: Float
        public let delayAfterStep: TimeInterval

        public init(target: ControlTarget, value: Float, delayAfterStep: TimeInterval = 0.0) {
            self.target = target
            self.value = value
            self.delayAfterStep = delayAfterStep
        }
    }

    private struct ButtonState {
        var isDown: Bool = false
        var downTimestamp: TimeInterval = 0.0
        var lastTapTimestamp: TimeInterval = 0.0
    }

    private let lock = NSLock()
    private var buttonStates: [ControlPortID: ButtonState] = [:]
    private var activePressedButtons = Set<ControlPortID>()

    public let doubleTapThreshold: TimeInterval = 0.250 // 250 ms
    public let longPressThreshold: TimeInterval = 0.500  // 500 ms

    public init() {}

    /// Evaluates a button press or release event and returns a recognized gesture if one completed.
    public func handleButtonEvent(
        portId: ControlPortID,
        isPressed: Bool,
        timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> GestureType? {
        lock.lock()
        defer { lock.unlock() }

        var state = buttonStates[portId] ?? ButtonState()

        if isPressed {
            state.isDown = true
            state.downTimestamp = timestamp
            activePressedButtons.insert(portId)
            buttonStates[portId] = state

            // Check Chord Trigger (multiple buttons pressed simultaneously)
            if activePressedButtons.count >= 2 {
                return .chord(buttons: activePressedButtons)
            }
            return nil
        } else {
            // Button Released
            state.isDown = false
            activePressedButtons.remove(portId)

            let pressDuration = timestamp - state.downTimestamp

            if pressDuration >= longPressThreshold {
                buttonStates[portId] = state
                return .longPress
            }

            let timeSinceLastTap = timestamp - state.lastTapTimestamp
            state.lastTapTimestamp = timestamp
            buttonStates[portId] = state

            if timeSinceLastTap <= doubleTapThreshold {
                return .doubleTap
            } else {
                return .singleTap
            }
        }
    }

    /// Asynchronously executes a sequence of timed macro steps with microsecond-accurate pauses.
    public func executeMacro(
        steps: [MacroStep],
        onStep: @Sendable (ControlTarget, Float) -> Void
    ) async {
        for step in steps {
            onStep(step.target, step.value)
            if step.delayAfterStep > 0 {
                try? await Task.sleep(nanoseconds: UInt64(step.delayAfterStep * 1_000_000_000))
            }
        }
    }
}
