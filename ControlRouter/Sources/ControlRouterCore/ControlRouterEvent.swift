import Foundation

/// Immutable event emitted when any state change or signal transmission occurs in ControlRouter.
public enum ControlRouterEvent: Sendable, Equatable {
    case engineStarted
    case engineStopped
    case deviceConnected(DeviceDescriptor)
    case deviceDisconnected(DeviceID)
    case bindingAdded(ControlBinding)
    case bindingRemoved(BindingID)
    case rawSignalReceived(portId: ControlPortID, signal: ControlSignal)
    case signalModulated(bindingId: BindingID, target: ControlTarget, value: Float)
    case macroStarted(MacroID)
    case macroCompleted(MacroID, steps: Int)
    case feedbackDispatched(target: HardwareFeedbackTarget, value: Float)
}

/// Thread-safe asynchronous event broadcaster for UI and monitoring subscribers.
public final class ControlEventBus: Sendable {
    public static let shared = ControlEventBus()

    private let continuationLock = NSLock()
    private final class Storage: @unchecked Sendable {
        var continuations: [UUID: AsyncStream<ControlRouterEvent>.Continuation] = [:]
    }
    private let storage = Storage()

    public init() {}

    /// Subscribes to the broadcast stream of all ControlRouter events.
    public func subscribe() -> AsyncStream<ControlRouterEvent> {
        AsyncStream { continuation in
            let id = UUID()
            continuationLock.lock()
            storage.continuations[id] = continuation
            continuationLock.unlock()

            continuation.onTermination = { [weak self] _ in
                guard let self = self else { return }
                self.continuationLock.lock()
                self.storage.continuations.removeValue(forKey: id)
                self.continuationLock.unlock()
            }
        }
    }

    /// Emits an event to all active stream subscribers.
    public func emit(_ event: ControlRouterEvent) {
        continuationLock.lock()
        let active = Array(storage.continuations.values)
        continuationLock.unlock()

        for cont in active {
            cont.yield(event)
        }
    }
}
