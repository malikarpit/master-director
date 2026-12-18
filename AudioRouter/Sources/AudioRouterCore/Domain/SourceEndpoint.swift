import Foundation
/// Operational state of a source endpoint.
public enum SourceEndpointState: String, Codable, Sendable {
    case active           // Actively streaming frames
    case dormant          // Available and capturable, but idle/paused
    case unavailable      // Process not running / no HAL object
    case permissionDenied // TCC capture access denied
}

/// A routable audio source — references a specific process instance or application.
public struct SourceEndpoint: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var bundleID: BundleID
    public var processObjectID: PlatformObjectHandle? // nil if process not currently registered
    public var displayName: String
    public var state: SourceEndpointState

    public init(
        id: UUID = UUID(),
        bundleID: BundleID,
        processObjectID: PlatformObjectHandle? = nil,
        displayName: String,
        state: SourceEndpointState = .dormant
    ) {
        self.id = id
        self.bundleID = bundleID
        self.processObjectID = processObjectID
        self.displayName = displayName
        self.state = state
    }

    public var sourceID: SourceID {
        SourceID(rawValue: id)
    }
}
