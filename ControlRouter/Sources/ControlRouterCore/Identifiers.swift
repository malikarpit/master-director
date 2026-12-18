import Foundation

/// Strongly-typed identifier for physical or virtual control hardware devices.
public struct DeviceID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

/// Strongly-typed identifier for an individual input/output control port on a device
/// (e.g. `midi-ch1-cc7`, `streamdeck-key-3`, `hid-dial-1`, `trackpad-touch`).
public struct ControlPortID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

/// Strongly-typed identifier for an active routing binding edge connecting a control source to a target.
public struct BindingID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String = UUID().uuidString) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

/// Strongly-typed identifier for a modulated target parameter (e.g. `audio.master.gain`, `video.lut.intensity`).
public struct TargetParameterID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}

/// Strongly-typed identifier for a multi-step macro sequence.
public struct MacroID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String = UUID().uuidString) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
}
