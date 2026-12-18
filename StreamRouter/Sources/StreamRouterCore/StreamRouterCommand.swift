import Foundation

/// Sealed state mutation commands dispatched to the StreamRouter engine.
public enum StreamRouterCommand: Sendable, Equatable {
    /// Creates and begins encoding for a new streaming broadcast session.
    case createSession(StreamManifest)

    /// Tears down an active session and frees hardware encoder resources.
    case destroySession(StreamSessionID)

    /// Attaches an outbound network transport endpoint to a session.
    case attachTransport(sessionId: StreamSessionID, transport: NetworkTransportType)

    /// Detaches an outbound network transport endpoint from a session.
    case detachTransport(sessionId: StreamSessionID, transport: NetworkTransportType)

    /// Mutates the target video encoding bitrate on-the-fly.
    case setDynamicBitrate(sessionId: StreamSessionID, targetBps: Int)

    /// Forces the hardware encoder to emit an immediate IDR keyframe.
    case requestKeyframe(sessionId: StreamSessionID)

    /// Updates program and preview tally flags for NDI/broadcast indicators.
    case setTally(sessionId: StreamSessionID, isProgram: Bool, isPreview: Bool)

    /// Gracefully terminates all active streams.
    case stopAllSessions
}
