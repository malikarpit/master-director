import Foundation

// MARK: - VisualCaptureError

/// Errors specific to the visual capture and processing pipeline.
public enum VisualCaptureError: Error, LocalizedError, Sendable {
    case sourceNotFound(String)
    case permissionDenied(String)
    case captureAlreadyActive
    case unsupported(String)
    case configurationInvalid(String)
    case encodingFailed(String)
    case recordingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .sourceNotFound(let msg): return "Source not found: \(msg)"
        case .permissionDenied(let msg): return "Permission denied: \(msg)"
        case .captureAlreadyActive: return "Capture is already active"
        case .unsupported(let msg): return "Unsupported: \(msg)"
        case .configurationInvalid(let msg): return "Invalid configuration: \(msg)"
        case .encodingFailed(let msg): return "Encoding failed: \(msg)"
        case .recordingFailed(let msg): return "Recording failed: \(msg)"
        }
    }
}
