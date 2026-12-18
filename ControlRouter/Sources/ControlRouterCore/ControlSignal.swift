import Foundation

/// High-resolution signal representation emitted by hardware input devices or conditioning filters.
public enum ControlSignal: Sendable, Equatable {
    /// Normalized continuous value in the range [0.0, 1.0] (faders, knobs, pressure).
    case continuous(Float)

    /// Bipolar continuous value in the range [-1.0, 1.0] (stereo balance, pitch bend).
    case bipolar(Float)

    /// Signed relative quadrature tick delta (endless rotary encoders, jog wheels).
    case encoderTick(Int)

    /// Binary state of a tactile button, switch, or foot pedal (true = pressed, false = released).
    case digital(Bool)

    /// 14-bit high-resolution integer in range [0, 16383] (MIDI Pitch Bend, Mackie MCU fader).
    case raw14Bit(UInt16)

    /// 2D normalized planar coordinate (trackpad touch centroid, joystick X/Y).
    case xyCoordinate(x: Float, y: Float)

    /// Extracts a normalized single-dimensional float value in range [0.0, 1.0].
    public var normalizedValue: Float {
        switch self {
        case .continuous(let val):
            return max(0.0, min(1.0, val))
        case .bipolar(let val):
            return max(0.0, min(1.0, (val + 1.0) * 0.5))
        case .encoderTick(let delta):
            return delta > 0 ? 1.0 : 0.0
        case .digital(let active):
            return active ? 1.0 : 0.0
        case .raw14Bit(let raw):
            return Float(raw) / 16383.0
        case .xyCoordinate(let x, _):
            return max(0.0, min(1.0, x))
        }
    }

    /// True if the signal represents an active digital trigger or non-zero motion.
    public var isActive: Bool {
        switch self {
        case .continuous(let val):
            return val > 0.001
        case .bipolar(let val):
            return abs(val) > 0.001
        case .encoderTick(let delta):
            return delta != 0
        case .digital(let active):
            return active
        case .raw14Bit(let raw):
            return raw > 0
        case .xyCoordinate(let x, let y):
            return x > 0.001 || y > 0.001
        }
    }
}
