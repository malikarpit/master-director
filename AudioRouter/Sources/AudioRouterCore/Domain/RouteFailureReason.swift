import Foundation

/// Canonical taxonomy of reasons why a route cannot be actively rendered by the runtime engine.
public enum RouteFailureReason: String, Sendable, Hashable, Codable, CustomStringConvertible {
    case sourceNotFound = "source_not_found"
    case destinationNotFound = "destination_not_found"
    case sourceProcessTerminated = "source_process_terminated"
    case sourceDeviceDisconnected = "source_device_disconnected"
    case sourceAudioInactive = "source_audio_inactive"
    case destinationDisconnected = "destination_disconnected"
    case destinationInactive = "destination_inactive"
    case permissionDenied = "permission_denied"
    case formatIncompatible = "format_incompatible"
    case backendUnavailable = "backend_unavailable"
    case unknown = "unknown"

    public var description: String {
        switch self {
        case .sourceNotFound:
            return "Source endpoint is not registered in routing graph."
        case .destinationNotFound:
            return "Destination endpoint is not registered in routing graph."
        case .sourceProcessTerminated:
            return "Source application is not running."
        case .sourceDeviceDisconnected:
            return "Source audio device is disconnected."
        case .sourceAudioInactive:
            return "Source application audio is inactive."
        case .destinationDisconnected:
            return "Destination audio device is disconnected."
        case .destinationInactive:
            return "Destination audio device is inactive."
        case .permissionDenied:
            return "Audio capture permission was denied."
        case .formatIncompatible:
            return "Incompatible audio format or sample rate."
        case .backendUnavailable:
            return "Route cannot be scheduled by the active audio backend."
        case .unknown:
            return "Unknown routing error."
        }
    }
}
