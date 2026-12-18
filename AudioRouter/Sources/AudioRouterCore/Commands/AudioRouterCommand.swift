import Foundation

/// All mutations to canonical routing state occur through commands.
public enum AudioRouterCommand: Sendable {
    case createRoute(CreateRouteCommand)
    case deleteRoute(DeleteRouteCommand)
    case setRouteEnabled(routeID: RouteID, enabled: Bool)
    case setRouteMuted(routeID: RouteID, isMuted: Bool)
    case setRouteGain(routeID: RouteID, gain: Float)
    case setRouteBalance(routeID: RouteID, balance: Float)
    case setRouteChannelMapping(routeID: RouteID, mapping: ChannelMapping)
    case setDefaultDestination(DestinationID?)
    case activateProfile(ProfileID)
    case createProfile(Profile)
    case updateProfile(Profile)
    case deleteProfile(ProfileID)
    case saveCurrentAsProfile(name: String)
    case addNode(GraphNode)
    case removeNode(NodeID)
    case addConnection(DAGConnection)
    case removeConnection(UUID)
    case updateConnection(DAGConnection)
    case reconcilePlatformState
}

/// Command payload for creating a new route between a source and a destination.
public struct CreateRouteCommand: Sendable, Hashable, Codable {
    public let sourceID: SourceID
    public let destinationID: DestinationID
    public let gain: Float
    public let balance: Float
    public let enabled: Bool
    public let channelMapping: ChannelMapping

    public init(
        sourceID: SourceID,
        destinationID: DestinationID,
        gain: Float = 1.0,
        balance: Float = 0.0,
        enabled: Bool = true,
        channelMapping: ChannelMapping = .stereoDirect
    ) {
        self.sourceID = sourceID
        self.destinationID = destinationID
        self.gain = gain
        self.balance = balance
        self.enabled = enabled
        self.channelMapping = channelMapping
    }
}

/// Command payload for removing an existing route.
public struct DeleteRouteCommand: Sendable, Hashable, Codable {
    public let routeID: RouteID

    public init(routeID: RouteID) {
        self.routeID = routeID
    }
}
