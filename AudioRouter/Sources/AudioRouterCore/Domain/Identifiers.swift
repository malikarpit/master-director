import Foundation
/// Opaque platform handle for runtime-bound audio objects (devices, processes, taps).
/// This is NOT a persistent identifier — it is volatile and session-scoped.
/// It exists in AudioRouterCore only to allow domain types to carry runtime bindings
/// without importing CoreAudio directly.
public struct PlatformObjectHandle: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible, ExpressibleByIntegerLiteral, Comparable {
    public typealias IntegerLiteralType = UInt32

    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public init<T: BinaryInteger>(_ value: T) {
        self.rawValue = UInt32(value)
    }

    public init(integerLiteral value: UInt32) {
        self.rawValue = value
    }

    public var description: String {
        "\(rawValue)"
    }

    public static func < (lhs: PlatformObjectHandle, rhs: PlatformObjectHandle) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public static func + (lhs: PlatformObjectHandle, rhs: UInt32) -> PlatformObjectHandle {
        PlatformObjectHandle(rawValue: lhs.rawValue + rhs)
    }

    public static func + (lhs: PlatformObjectHandle, rhs: Int) -> PlatformObjectHandle {
        PlatformObjectHandle(rawValue: UInt32(Int(lhs.rawValue) + rhs))
    }

    public static func - (lhs: PlatformObjectHandle, rhs: UInt32) -> PlatformObjectHandle {
        PlatformObjectHandle(rawValue: lhs.rawValue - rhs)
    }

    public static func - (lhs: PlatformObjectHandle, rhs: Int) -> PlatformObjectHandle {
        PlatformObjectHandle(rawValue: UInt32(Int(lhs.rawValue) - rhs))
    }
}

// ── M11 Stable Domain Identifier Contracts ──

/// Protocol governing all persistent logical entity identifiers in AudioRouter.
public protocol AudioRouterIdentifier: Hashable, Codable, Sendable, Identifiable, CustomStringConvertible {
    var rawValue: UUID { get }
}

public extension AudioRouterIdentifier {
    var id: UUID { rawValue }
}

/// Stable logical identity for an audio source (application, process, input device, bus).
public struct SourceID: AudioRouterIdentifier {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String {
        "Source(\(rawValue.uuidString.prefix(8)))"
    }
}

/// Stable logical identity for an audio destination (physical device, virtual device, bus).
public struct DestinationID: AudioRouterIdentifier {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String {
        "Destination(\(rawValue.uuidString.prefix(8)))"
    }
}

/// Unique route identity (UUID-based).
public struct RouteID: AudioRouterIdentifier {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String {
        "Route(\(rawValue.uuidString.prefix(8)))"
    }
}

/// Unique node identity in the routing graph.
public struct NodeID: AudioRouterIdentifier {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String {
        "Node(\(rawValue.uuidString.prefix(8)))"
    }
}

/// Unique bus identity.
public struct BusID: AudioRouterIdentifier {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String {
        "Bus(\(rawValue.uuidString.prefix(8)))"
    }
}

/// Unique profile/preset identity.
public struct ProfileID: AudioRouterIdentifier {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String {
        "Profile(\(rawValue.uuidString.prefix(8)))"
    }
}

/// Unique automation rule identity.
public struct AutomationRuleID: AudioRouterIdentifier {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String {
        "Rule(\(rawValue.uuidString.prefix(8)))"
    }
}

/// Unique execution plan identity.
public struct ExecutionPlanID: AudioRouterIdentifier {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String {
        "Plan(\(rawValue.uuidString.prefix(8)))"
    }
}

/// Unique execution adapter identity.
public struct AdapterID: AudioRouterIdentifier {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String {
        "Adapter(\(rawValue.uuidString.prefix(8)))"
    }
}

/// Monotonically increasing state revision counter.
public struct StateRevision: RawRepresentable, Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public let rawValue: UInt64

    public init(rawValue: UInt64 = 1) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public static func < (lhs: StateRevision, rhs: StateRevision) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public func next() -> StateRevision {
        StateRevision(rawValue: rawValue &+ 1)
    }

    public var description: String {
        "rev(\(rawValue))"
    }
}

// ── Internal / Platform Identity Types (Encapsulated) ──

/// Stable persistent identity for a physical/virtual audio device.
/// Corresponds to Core Audio `kAudioDevicePropertyDeviceUID`.
public struct DeviceUID: Hashable, Codable, Sendable, CustomStringConvertible, ExpressibleByStringLiteral {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public var description: String {
        rawValue
    }
}

/// Stable grouping identity for an application (e.g. `com.spotify.client`).
public struct BundleID: Hashable, Codable, Sendable, CustomStringConvertible, ExpressibleByStringLiteral {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public var description: String {
        rawValue
    }
}

/// Backward compatibility alias for GraphRevision.
public typealias GraphRevision = StateRevision
public extension GraphRevision {
    var value: UInt64 { rawValue }
    init(value: UInt64) { self.init(rawValue: value) }
}
