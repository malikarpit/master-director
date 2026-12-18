import Foundation
import AudioRouterCore

/// Presentation model representing an individual browser tab within a parent browser process channel strip.
public struct MixerTabItem: Identifiable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let origin: String?
    public let url: String?
    public let isAudible: Bool
    public let isIndependentlyRoutable: Bool

    public init(
        id: String,
        title: String,
        origin: String? = nil,
        url: String? = nil,
        isAudible: Bool = false,
        isIndependentlyRoutable: Bool = false
    ) {
        self.id = id
        self.title = title
        self.origin = origin
        self.url = url
        self.isAudible = isAudible
        self.isIndependentlyRoutable = isIndependentlyRoutable
    }
}

/// Presentation model representing an audio source channel strip in the mixer.
public struct MixerChannel: Identifiable, Sendable, Hashable {
    public let id: SourceID
    public let title: String
    public let subtitle: String?
    public let iconName: String
    public let bundleIdentifier: String?
    public let kind: SourceKind
    public let availability: Availability
    public let activeRoutes: [MixerRoute]
    public let childTabs: [MixerTabItem]

    public var isAvailable: Bool { availability.isAvailable }
    public var routeCount: Int { activeRoutes.count }

    public init(
        id: SourceID,
        title: String,
        subtitle: String?,
        iconName: String,
        bundleIdentifier: String?,
        kind: SourceKind,
        availability: Availability,
        activeRoutes: [MixerRoute],
        childTabs: [MixerTabItem] = []
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.iconName = iconName
        self.bundleIdentifier = bundleIdentifier
        self.kind = kind
        self.availability = availability
        self.activeRoutes = activeRoutes
        self.childTabs = childTabs
    }
}

/// Presentation model representing an audio output destination in the master rack.
public struct MixerDestination: Identifiable, Sendable, Hashable {
    public let id: DestinationID
    public let title: String
    public let kind: DestinationKind
    public let capabilities: DestinationCapabilities
    public let availability: Availability
    public let isDefault: Bool
    public let incomingSourceIDs: [SourceID]

    public var isAvailable: Bool { availability.isAvailable }

    public var formatDescription: String {
        let sr = Int(capabilities.supportedSampleRates.first ?? 44100)
        let khz = Double(sr) / 1000.0
        return String(format: "%.1f kHz • %d ch", khz, capabilities.outputChannelCount)
    }

    public init(
        id: DestinationID,
        title: String,
        kind: DestinationKind,
        capabilities: DestinationCapabilities,
        availability: Availability,
        isDefault: Bool,
        incomingSourceIDs: [SourceID]
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.capabilities = capabilities
        self.availability = availability
        self.isDefault = isDefault
        self.incomingSourceIDs = incomingSourceIDs
    }
}

/// Presentation model representing an individual route edge under a source channel strip.
public struct MixerRoute: Identifiable, Sendable, Hashable {
    public let id: RouteID
    public let sourceID: SourceID
    public let destinationID: DestinationID
    public let destinationName: String
    public let gain: Float
    public let gainDB: Float
    public let balance: Float
    public let isMuted: Bool
    public let isEnabled: Bool
    public let actualState: RouteActualState
    public let desiredState: RouteDesiredState
    public let failureReason: String?
    public let failureReasonCode: RouteFailureReason?

    public init(
        id: RouteID,
        sourceID: SourceID,
        destinationID: DestinationID,
        destinationName: String,
        gain: Float,
        gainDB: Float,
        balance: Float,
        isMuted: Bool,
        isEnabled: Bool,
        actualState: RouteActualState = .running,
        desiredState: RouteDesiredState = .active,
        failureReason: String? = nil,
        failureReasonCode: RouteFailureReason? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.destinationID = destinationID
        self.destinationName = destinationName
        self.gain = gain
        self.gainDB = gainDB
        self.balance = balance
        self.isMuted = isMuted
        self.isEnabled = isEnabled
        self.actualState = actualState
        self.desiredState = desiredState
        self.failureReason = failureReason
        self.failureReasonCode = failureReasonCode
    }
}

/// Dedicated high-frequency observational telemetry store.
/// Decoupled from structural channel state to avoid unnecessary SwiftUI view rebuilds.
@MainActor
public final class MixerTelemetry: ObservableObject {
    @Published public private(set) var routeLevels: [RouteID: Float] = [:]
    @Published public private(set) var destinationLevels: [DestinationID: Float] = [:]

    public init() {}

    public func level(for routeID: RouteID) -> Float {
        routeLevels[routeID] ?? 0.0
    }

    public func level(for destinationID: DestinationID) -> Float {
        destinationLevels[destinationID] ?? 0.0
    }

    public func update(with snapshot: MeterSnapshot, routes: [MixerRoute]) {
        for (routeID, val) in snapshot.routeMeters {
            routeLevels[routeID] = val.peakLinear
        }

        var aggregated: [DestinationID: Float] = [:]
        for (dstID, val) in snapshot.destinationMeters {
            aggregated[dstID] = val.peakLinear
        }
        for route in routes {
            let reading = routeLevels[route.id] ?? 0.0
            let current = aggregated[route.destinationID] ?? 0.0
            if reading > current {
                aggregated[route.destinationID] = reading
            }
        }
        self.destinationLevels = aggregated
    }

    public func clear() {
        routeLevels.removeAll()
        destinationLevels.removeAll()
    }
}
