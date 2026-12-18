import Foundation

/// Sealed command enumeration driving all state mutations in the ControlRouter engine.
public enum ControlRouterCommand: Sendable, Equatable {
    /// Registers a newly discovered hardware device and its exposed ports.
    case registerDevice(DeviceDescriptor)

    /// Unregisters a disconnected hardware device.
    case unregisterDevice(DeviceID)

    /// Creates an active routing binding between a hardware port and a target destination.
    case addBinding(ControlBinding)

    /// Removes an existing routing binding by its unique identifier.
    case removeBinding(BindingID)

    /// Updates the signal conditioning parameters for an existing binding edge.
    case updateBindingProfile(bindingId: BindingID, profile: ConditioningProfile)

    /// Enables or disables an active binding without deleting it.
    case setBindingEnabled(bindingId: BindingID, enabled: Bool)

    /// Injects a synthetic or manual raw control signal into the processing pipeline.
    case injectRawSignal(portId: ControlPortID, signal: ControlSignal)

    /// Triggers the execution of a pre-configured macro sequence.
    case triggerMacro(MacroID)

    /// Resets all active bindings and conditioning parameters to defaults.
    case resetAllBindings
}
