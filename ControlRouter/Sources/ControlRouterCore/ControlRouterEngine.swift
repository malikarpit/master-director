import Foundation

/// Immutable snapshot representing the entire state of the ControlRouter engine at an instant in time.
public struct ControlRouterSnapshot: Sendable, Equatable {
    public let isRunning: Bool
    public let registeredDevices: [DeviceDescriptor]
    public let activeBindings: [ControlBinding]
    public let eventRateHz: Double
    public let timestamp: Date

    public init(
        isRunning: Bool,
        registeredDevices: [DeviceDescriptor],
        activeBindings: [ControlBinding],
        eventRateHz: Double = 0.0,
        timestamp: Date = Date()
    ) {
        self.isRunning = isRunning
        self.registeredDevices = registeredDevices
        self.activeBindings = activeBindings
        self.eventRateHz = eventRateHz
        self.timestamp = timestamp
    }
}

/// Public actor facade contract implemented by the ControlRouter runtime engine.
public protocol ControlRouterEngineProtocol: Actor {
    /// Indicates whether the engine is actively listening to hardware inputs and dispatching modulation.
    var isRunning: Bool { get }

    /// Returns a full immutable snapshot of current engine state.
    var currentSnapshot: ControlRouterSnapshot { get }

    /// Starts all hardware ingestion listeners, signal conditioning workers, and feedback dispatchers.
    func start() async throws

    /// Stops all background listeners and flushes pending events.
    func stop() async throws

    /// Dispatches a sealed state mutation command.
    func dispatch(_ command: ControlRouterCommand) async throws

    /// Subscribes to the live stream of system events.
    func events() -> AsyncStream<ControlRouterEvent>
}
