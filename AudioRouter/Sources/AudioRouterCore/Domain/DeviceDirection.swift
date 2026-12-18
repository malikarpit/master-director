import Foundation

/// Audio flow direction supported by an audio endpoint or device.
public enum DeviceDirection: String, Codable, Sendable {
    case input
    case output
    case duplex
}
