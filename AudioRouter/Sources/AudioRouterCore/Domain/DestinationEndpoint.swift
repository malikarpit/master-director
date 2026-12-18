import Foundation

/// A routable audio destination — references a physical/virtual device by UID.
public struct DestinationEndpoint: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var deviceUID: DeviceUID
    public var displayName: String

    public init(
        id: UUID = UUID(),
        deviceUID: DeviceUID,
        displayName: String
    ) {
        self.id = id
        self.deviceUID = deviceUID
        self.displayName = displayName
    }

    public var destinationID: DestinationID {
        DestinationID(rawValue: id)
    }
}
