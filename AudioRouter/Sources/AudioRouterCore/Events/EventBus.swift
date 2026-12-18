import Foundation

/// Actor-isolated event bus using AsyncStream for cross-isolation publish/subscribe.
public actor EventBus {
    private var continuations: [UUID: AsyncStream<any DomainEvent>.Continuation] = [:]

    public init() {}

    /// Publish a domain event to all active subscribers.
    public func publish(_ event: any DomainEvent) {
        for continuation in continuations.values {
            continuation.yield(event)
        }
    }

    /// Subscribe to all domain events.
    public func subscribe() -> AsyncStream<any DomainEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            continuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { [weak self] in
                    await self?.unsubscribe(id: id)
                }
            }
        }
    }

    /// Unsubscribe an active subscriber by ID.
    public func unsubscribe(id: UUID) {
        continuations.removeValue(forKey: id)
    }

    /// Number of active subscribers (for testing and metrics).
    public var subscriberCount: Int {
        continuations.count
    }
}
