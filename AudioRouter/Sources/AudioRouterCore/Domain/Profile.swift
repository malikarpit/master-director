import Foundation

/// Declarative selector resolving an audio source application, browser tab, or system default.
public enum SourceSelector: Codable, Hashable, Sendable {
    case bundleID(String)
    case processName(String)
    case browserTab(origin: String?, titlePattern: String?)
    case systemDefault
}

/// Declarative selector resolving a target output device.
public enum DestinationSelector: Codable, Hashable, Sendable {
    case deviceUID(String)
    case deviceName(String)
    case transportType(TransportType)
    case systemDefaultOutput
}

/// User preference ordering for selecting output devices.
public struct DestinationPreference: Codable, Hashable, Sendable {
    public let priority: Int
    public let selector: DestinationSelector

    public init(priority: Int, selector: DestinationSelector) {
        self.priority = priority
        self.selector = selector
    }
}

/// Declarative routing intention capturing user routing goals without platform pointers.
public struct RouteIntent: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var sourceSelector: SourceSelector
    public var destinationSelector: DestinationSelector
    public var gain: Float
    public var balance: Float
    public var isMuted: Bool
    public var isEnabled: Bool
    public var channelMapping: ChannelMapping

    public init(
        id: UUID = UUID(),
        sourceSelector: SourceSelector,
        destinationSelector: DestinationSelector,
        gain: Float = 1.0,
        balance: Float = 0.0,
        isMuted: Bool = false,
        isEnabled: Bool = true,
        channelMapping: ChannelMapping = .stereoDirect
    ) {
        self.id = id
        self.sourceSelector = sourceSelector
        self.destinationSelector = destinationSelector
        self.gain = gain
        self.balance = balance
        self.isMuted = isMuted
        self.isEnabled = isEnabled
        self.channelMapping = channelMapping
    }

    /// Validates routing parameters against acceptable ranges (Gate 4).
    public func validate() throws {
        guard gain >= 0.0 && gain <= 4.0 else {
            throw AudioRouterError.invalidProfile("Gain \(gain) out of bounds [0.0, 4.0].")
        }
        guard balance >= -1.0 && balance <= 1.0 else {
            throw AudioRouterError.invalidProfile("Balance/pan \(balance) out of bounds [-1.0, 1.0].")
        }
    }
}

/// Declarative persistent profile capturing user routing intent, parameters, and layout.
/// Strictly excludes ephemeral platform pointers (AudioObjectID, CATap, pid_t).
public struct Profile: Identifiable, Codable, Hashable, Sendable {
    public let id: ProfileID
    public var name: String
    public var isDefault: Bool
    public var routingIntent: [RouteIntent]
    public var destinationPreferences: [DestinationPreference]
    public var layoutMetadata: [NodeID: GraphPoint]
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: ProfileID = ProfileID(),
        name: String,
        isDefault: Bool = false,
        routingIntent: [RouteIntent] = [],
        destinationPreferences: [DestinationPreference] = [],
        layoutMetadata: [NodeID: GraphPoint] = [:],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
        self.routingIntent = routingIntent
        self.destinationPreferences = destinationPreferences
        self.layoutMetadata = layoutMetadata
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Validates the profile and all nested route intents.
    public func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AudioRouterError.invalidProfile("Profile name cannot be empty.")
        }
        for intent in routingIntent {
            try intent.validate()
        }
    }
}
