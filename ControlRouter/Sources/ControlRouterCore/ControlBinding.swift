import Foundation

/// Mathematical curve model used to shape raw input values.
public enum CurveType: Sendable, Equatable, Hashable {
    case linear
    case audioLogarithmic
    case exponential(gamma: Float)
    case sigmoid(steepness: Float)
    case cubicBezier(p1x: Float, p1y: Float, p2x: Float, p2y: Float)
}

/// Dynamic signal conditioning profile applied to a routing binding edge.
public struct ConditioningProfile: Sendable, Equatable {
    /// Noise hysteresis deadband threshold [0.0, 0.05]. Jitter smaller than this is suppressed.
    public var hysteresisThreshold: Float

    /// Exponential Moving Average (EMA) low-pass smoothing factor alpha in range (0.0, 1.0].
    public var smoothingFactor: Float

    /// Mathematical transfer curve applied to normalized inputs.
    public var curve: CurveType

    /// Rotary encoder acceleration factor alpha (e.g. 2.5).
    public var encoderAcceleration: Float

    /// Rotary encoder non-linear acceleration exponent beta (e.g. 1.5).
    public var encoderExponent: Float

    /// Inverts the output response (1.0 -> 0.0).
    public var isInverted: Bool

    /// Minimum output range clamp.
    public var outputMin: Float

    /// Maximum output range clamp.
    public var outputMax: Float

    public init(
        hysteresisThreshold: Float = 0.008,
        smoothingFactor: Float = 0.35,
        curve: CurveType = .linear,
        encoderAcceleration: Float = 2.5,
        encoderExponent: Float = 1.5,
        isInverted: Bool = false,
        outputMin: Float = 0.0,
        outputMax: Float = 1.0
    ) {
        self.hysteresisThreshold = hysteresisThreshold
        self.smoothingFactor = smoothingFactor
        self.curve = curve
        self.encoderAcceleration = encoderAcceleration
        self.encoderExponent = encoderExponent
        self.isInverted = isInverted
        self.outputMin = outputMin
        self.outputMax = outputMax
    }

    /// Default profile suitable for analog potentiometers and motorized faders.
    public static var audioFaderDefault: ConditioningProfile {
        ConditioningProfile(
            hysteresisThreshold: 0.005,
            smoothingFactor: 0.40,
            curve: .audioLogarithmic,
            outputMin: 0.0,
            outputMax: 1.0
        )
    }

    /// Default profile suitable for endless rotary encoders (v-pots and dials).
    public static var rotaryEncoderDefault: ConditioningProfile {
        ConditioningProfile(
            hysteresisThreshold: 0.0,
            smoothingFactor: 0.85,
            curve: .linear,
            encoderAcceleration: 3.0,
            encoderExponent: 1.6,
            outputMin: 0.0,
            outputMax: 1.0
        )
    }
}

/// Binding edge connecting a single hardware source port to a target modulation destination.
public struct ControlBinding: Identifiable, Sendable, Equatable {
    public let id: BindingID
    public let sourcePortId: ControlPortID
    public let target: ControlTarget
    public var profile: ConditioningProfile
    public var isEnabled: Bool

    public init(
        id: BindingID = BindingID(),
        sourcePortId: ControlPortID,
        target: ControlTarget,
        profile: ConditioningProfile = ConditioningProfile(),
        isEnabled: Bool = true
    ) {
        self.id = id
        self.sourcePortId = sourcePortId
        self.target = target
        self.profile = profile
        self.isEnabled = isEnabled
    }
}
