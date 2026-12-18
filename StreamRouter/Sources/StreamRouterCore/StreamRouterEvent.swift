import Foundation

/// Immutable telemetry events broadcast by the StreamRouter transmission engine.
public enum StreamRouterEvent: Sendable, Equatable {
    case engineStarted
    case engineStopped
    case sessionCreated(StreamManifest)
    case sessionDestroyed(StreamSessionID)
    case transportAttached(StreamSessionID, NetworkTransportType)
    case transportDetached(StreamSessionID, NetworkTransportType)
    case peerConnected(StreamSessionID, PeerEndpointID)
    case peerDisconnected(StreamSessionID, PeerEndpointID)
    case bitrateAdapted(sessionId: StreamSessionID, newBps: Int, rttMs: Double, lossRatio: Double)
    case keyframeEmitted(sessionId: StreamSessionID, pts: Double)
    case packetDropped(sessionId: StreamSessionID, count: Int)
    case tallyChanged(sessionId: StreamSessionID, isProgram: Bool, isPreview: Bool)
}

/// Lock-free asynchronous stream event publisher for UI and analytics consumers.
public final class StreamEventBus: Sendable {
    public static let shared = StreamEventBus()

    private let lock = NSLock()
    private final class Storage: @unchecked Sendable {
        var continuations: [UUID: AsyncStream<StreamRouterEvent>.Continuation] = [:]
    }
    private let storage = Storage()

    public init() {}

    /// Subscribes to the live broadcast stream of StreamRouter events.
    public func subscribe() -> AsyncStream<StreamRouterEvent> {
        AsyncStream { continuation in
            let id = UUID()
            lock.lock()
            storage.continuations[id] = continuation
            lock.unlock()

            continuation.onTermination = { [weak self] _ in
                guard let self = self else { return }
                self.lock.lock()
                self.storage.continuations.removeValue(forKey: id)
                self.lock.unlock()
            }
        }
    }

    /// Dispatches an event to all active stream subscribers.
    public func emit(_ event: StreamRouterEvent) {
        lock.lock()
        let active = Array(storage.continuations.values)
        lock.unlock()

        for cont in active {
            cont.yield(event)
        }
    }
}
