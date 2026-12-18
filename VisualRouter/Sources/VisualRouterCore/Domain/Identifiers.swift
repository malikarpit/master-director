import Foundation

// MARK: - VisualSourceID

/// Uniquely identifies a visual capture source (screen, window, application, or camera).
public struct VisualSourceID: Hashable, Codable, Sendable, CustomStringConvertible, RawRepresentable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ value: String) {
        self.rawValue = value
    }

    /// Create from a display ID.
    public static func display(_ displayID: UInt32) -> VisualSourceID {
        VisualSourceID("display:\(displayID)")
    }

    /// Create from a window ID.
    public static func window(_ windowID: UInt32) -> VisualSourceID {
        VisualSourceID("window:\(windowID)")
    }

    /// Create from a process (application).
    public static func application(pid: Int32, bundleID: String) -> VisualSourceID {
        VisualSourceID("app:\(pid):\(bundleID)")
    }

    /// Create from a camera device UID.
    public static func camera(_ deviceUID: String) -> VisualSourceID {
        VisualSourceID("camera:\(deviceUID)")
    }

    public var description: String { rawValue }
}

// MARK: - VisualRouteID

/// Uniquely identifies an active visual route (source → pipeline → output).
public struct VisualRouteID: Hashable, Codable, Sendable, CustomStringConvertible, RawRepresentable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ value: String) {
        self.rawValue = value
    }

    /// Generate a unique route ID.
    public static func generate() -> VisualRouteID {
        VisualRouteID(UUID().uuidString)
    }

    public var description: String { rawValue }
}

// MARK: - DisplayOutputID

/// Uniquely identifies a display output destination (built-in, HDMI, USB-C, AirPlay).
public struct DisplayOutputID: Hashable, Codable, Sendable, CustomStringConvertible, RawRepresentable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public init(_ displayID: UInt32) {
        self.rawValue = displayID
    }

    /// The built-in display (main screen).
    public static let builtIn = DisplayOutputID(1)

    public var description: String { "Display(\(rawValue))" }
}

// MARK: - PipelineFilterID

/// Uniquely identifies a filter node in the visual processing chain.
public struct PipelineFilterID: Hashable, Codable, Sendable, CustomStringConvertible, RawRepresentable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ name: String) {
        self.rawValue = name
    }

    public var description: String { rawValue }
}
