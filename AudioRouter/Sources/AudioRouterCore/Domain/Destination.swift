import Foundation

/// Public domain model representing an audio destination.
public struct Destination: Identifiable, Hashable, Codable, Sendable {
    public let id: DestinationID
    public let displayName: String
    public let platformUID: String?
    public let kind: DestinationKind
    public let capabilities: DestinationCapabilities
    public var availability: Availability

    public init(
        id: DestinationID = DestinationID(),
        displayName: String,
        platformUID: String? = nil,
        kind: DestinationKind = .physicalOutput,
        capabilities: DestinationCapabilities = DestinationCapabilities(),
        availability: Availability = .available
    ) {
        self.id = id
        self.displayName = displayName
        self.platformUID = platformUID
        self.kind = kind
        self.capabilities = capabilities
        self.availability = availability
    }
}

public enum DestinationKind: String, Codable, Sendable {
    case physicalOutput
    case virtualOutput
    case bus
}

public struct DestinationCapabilities: Hashable, Codable, Sendable {
    public let outputChannelCount: Int
    public let supportedSampleRates: [Double]
    public let supportsVolumeControl: Bool
    public let transportType: TransportType?

    public init(
        outputChannelCount: Int = 2,
        supportedSampleRates: [Double] = [44100.0, 48000.0],
        supportsVolumeControl: Bool = true,
        transportType: TransportType? = nil
    ) {
        self.outputChannelCount = outputChannelCount
        self.supportedSampleRates = supportedSampleRates
        self.supportsVolumeControl = supportsVolumeControl
        self.transportType = transportType
    }
}
