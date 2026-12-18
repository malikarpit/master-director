import Foundation

/// Thread-safe multicast stream broadcaster for UI and control-plane subscribers.
public final class BroadcastStream<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<T>.Continuation] = [:]
    private var onSubscriberCountChanged: (@Sendable (Int) -> Void)?

    public init(onSubscriberCountChanged: (@Sendable (Int) -> Void)? = nil) {
        self.onSubscriberCountChanged = onSubscriberCountChanged
    }

    public func subscribe() -> AsyncStream<T> {
        let id = UUID()
        return AsyncStream { continuation in
            lock.lock()
            continuations[id] = continuation
            let count = continuations.count
            let callback = onSubscriberCountChanged
            lock.unlock()

            callback?(count)

            continuation.onTermination = { [weak self] _ in
                self?.unsubscribe(id)
            }
        }
    }

    public func yield(_ value: T) {
        lock.lock()
        let targets = Array(continuations.values)
        lock.unlock()

        for continuation in targets {
            continuation.yield(value)
        }
    }

    public func unsubscribe(_ id: UUID) {
        lock.lock()
        continuations.removeValue(forKey: id)
        let count = continuations.count
        let callback = onSubscriberCountChanged
        lock.unlock()

        callback?(count)
    }

    public var subscriberCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return continuations.count
    }
}
