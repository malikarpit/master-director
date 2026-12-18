import Foundation
import CoreGraphics

// MARK: - DisplayConnectionType

/// How a display is physically or wirelessly connected.
public enum DisplayConnectionType: String, Codable, Sendable, Hashable {
    case builtIn = "builtIn"
    case hdmi = "hdmi"
    case usbc = "usbc"
    case displayPort = "displayPort"
    case thunderbolt = "thunderbolt"
    case airplay = "airplay"
    case virtualDisplay = "virtualDisplay"
    case unknown = "unknown"
}

// MARK: - DisplayDestination

/// Describes a display output where processed visual frames can be routed.
public struct DisplayDestination: Sendable, Hashable, Identifiable {
    public let id: DisplayOutputID
    public let name: String
    public let resolution: CGSize
    public let refreshRate: Double
    public let colorSpaceName: String
    public let connectionType: DisplayConnectionType
    public let isConnected: Bool
    public let isMain: Bool
    public let scaleFactor: CGFloat

    public init(
        id: DisplayOutputID,
        name: String,
        resolution: CGSize,
        refreshRate: Double = 60.0,
        colorSpaceName: String = "sRGB",
        connectionType: DisplayConnectionType = .unknown,
        isConnected: Bool = true,
        isMain: Bool = false,
        scaleFactor: CGFloat = 2.0
    ) {
        self.id = id
        self.name = name
        self.resolution = resolution
        self.refreshRate = refreshRate
        self.colorSpaceName = colorSpaceName
        self.connectionType = connectionType
        self.isConnected = isConnected
        self.isMain = isMain
        self.scaleFactor = scaleFactor
    }
}
