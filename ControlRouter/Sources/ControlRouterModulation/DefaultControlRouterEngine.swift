import Foundation
import ControlRouterCore
import ControlRouterPlatform
import ControlRouterKernel

/// Production actor implementation of the ControlRouter engine facade.
public actor DefaultControlRouterEngine: ControlRouterEngineProtocol {
    public private(set) var isRunning: Bool = false

    private var devices: [DeviceID: DeviceDescriptor] = [:]
    private var bindings: [BindingID: ControlBinding] = [:]

    // Platform Managers
    private let hidManager = IOKitHIDManager()
    private let midiManager = CoreMIDIManager()
    private let streamDeckManager = StreamDeckDeviceManager()
    private let oscManager = OSCServerManager()
    private let eventTapManager = CGEventTapManager()
    private let trackpadManager = MultitouchTrackpadManager()

    // Kernel & Modulation Units
    private let atomicParameters: AtomicControlParameters
    private let signalConditioner = SignalConditioner()
    private let rotaryIntegrator = RotaryEncoderIntegrator()
    private let macroSequencer = MacroSequencer()
    public let modulationBridge: AVModulationBridge
    public let feedbackController: HardwareFeedbackController
    public let syntheticInjector = SyntheticEventInjector()
    public let virtualMidiPublisher = VirtualDevicePublisher()

    private let enableHardwareTaps: Bool
    private var eventCount: UInt64 = 0
    private var startTime: Date?

    public init(enableHardwareTaps: Bool = (ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil)) {
        self.enableHardwareTaps = enableHardwareTaps
        let params = AtomicControlParameters()
        self.atomicParameters = params
        self.modulationBridge = AVModulationBridge(atomicParameters: params)
        self.feedbackController = HardwareFeedbackController(midiManager: midiManager, streamDeckManager: streamDeckManager)
    }

    public var currentSnapshot: ControlRouterSnapshot {
        let elapsed = startTime.map { Date().timeIntervalSince($0) } ?? 1.0
        let rate = elapsed > 0 ? Double(eventCount) / elapsed : 0.0
        return ControlRouterSnapshot(
            isRunning: isRunning,
            registeredDevices: Array(devices.values),
            activeBindings: Array(bindings.values),
            eventRateHz: rate,
            timestamp: Date()
        )
    }

    public func start() async throws {
        guard !isRunning else { return }

        setupPlatformCallbacks()

        if enableHardwareTaps {
            hidManager.start()
            midiManager.start()
            streamDeckManager.start()
            oscManager.start()
            eventTapManager.start()
            trackpadManager.start()
            virtualMidiPublisher.publish()
        }

        isRunning = true
        startTime = Date()
        ControlEventBus.shared.emit(.engineStarted)
    }

    public func stop() async throws {
        guard isRunning else { return }

        if enableHardwareTaps {
            hidManager.stop()
            midiManager.stop()
            streamDeckManager.stop()
            oscManager.stop()
            eventTapManager.stop()
            trackpadManager.stop()
            virtualMidiPublisher.unpublish()
        }

        isRunning = false
        ControlEventBus.shared.emit(.engineStopped)
    }

    public func dispatch(_ command: ControlRouterCommand) async throws {
        switch command {
        case .registerDevice(let desc):
            devices[desc.id] = desc
            ControlEventBus.shared.emit(.deviceConnected(desc))

        case .unregisterDevice(let id):
            devices.removeValue(forKey: id)
            ControlEventBus.shared.emit(.deviceDisconnected(id))

        case .addBinding(let binding):
            bindings[binding.id] = binding
            ControlEventBus.shared.emit(.bindingAdded(binding))

        case .removeBinding(let id):
            bindings.removeValue(forKey: id)
            ControlEventBus.shared.emit(.bindingRemoved(id))

        case .updateBindingProfile(let id, let profile):
            if var binding = bindings[id] {
                binding.profile = profile
                bindings[id] = binding
            }

        case .setBindingEnabled(let id, let enabled):
            if var binding = bindings[id] {
                binding.isEnabled = enabled
                bindings[id] = binding
            }

        case .injectRawSignal(let portId, let signal):
            handleInboundSignal(portId: portId, signal: signal)

        case .triggerMacro(let macroId):
            ControlEventBus.shared.emit(.macroStarted(macroId))
            // Trigger configured macro
            ControlEventBus.shared.emit(.macroCompleted(macroId, steps: 1))

        case .resetAllBindings:
            bindings.removeAll()
        }
    }

    public func events() -> AsyncStream<ControlRouterEvent> {
        ControlEventBus.shared.subscribe()
    }

    // MARK: - Internal Routing & Signal Processing

    private func setupPlatformCallbacks() {
        let signalHandler: @Sendable (ControlPortID, ControlSignal) -> Void = { [weak self] portId, signal in
            Task { [weak self] in
                await self?.handleInboundSignal(portId: portId, signal: signal)
            }
        }

        hidManager.onSignal = signalHandler
        midiManager.onSignal = signalHandler
        streamDeckManager.onSignal = signalHandler
        oscManager.onSignal = signalHandler
        eventTapManager.onSignal = signalHandler
        trackpadManager.onSignal = signalHandler

        let devConnectedHandler: @Sendable (DeviceDescriptor) -> Void = { [weak self] desc in
            Task { [weak self] in
                _ = try? await self?.dispatch(.registerDevice(desc))
            }
        }

        let devDisconnectedHandler: @Sendable (DeviceID) -> Void = { [weak self] id in
            Task { [weak self] in
                _ = try? await self?.dispatch(.unregisterDevice(id))
            }
        }

        hidManager.onDeviceConnected = devConnectedHandler
        hidManager.onDeviceDisconnected = devDisconnectedHandler
        midiManager.onDeviceConnected = devConnectedHandler
        midiManager.onDeviceDisconnected = devDisconnectedHandler
        streamDeckManager.onDeviceConnected = devConnectedHandler
        streamDeckManager.onDeviceDisconnected = devDisconnectedHandler
    }

    private func handleInboundSignal(portId: ControlPortID, signal: ControlSignal) {
        eventCount += 1
        ControlEventBus.shared.emit(.rawSignalReceived(portId: portId, signal: signal))

        // Match all active bindings connected to this port
        let matchingBindings = bindings.values.filter { $0.sourcePortId == portId && $0.isEnabled }

        for binding in matchingBindings {
            processBinding(binding: binding, signal: signal)
        }
    }

    private func processBinding(binding: ControlBinding, signal: ControlSignal) {
        let conditionedValue: Float

        switch signal {
        case .continuous(let raw):
            // 1. Hysteresis & EMA filter
            guard let filtered = signalConditioner.process(raw: raw, portId: binding.sourcePortId, profile: binding.profile) else {
                return // Suppressed by deadband
            }
            // 2. Ballistics Curve evaluation
            conditionedValue = BallisticsEngine.evaluate(input: filtered, profile: binding.profile)

        case .bipolar(let val):
            let normalized = (val + 1.0) * 0.5
            guard let filtered = signalConditioner.process(raw: normalized, portId: binding.sourcePortId, profile: binding.profile) else {
                return
            }
            conditionedValue = BallisticsEngine.evaluate(input: filtered, profile: binding.profile)

        case .encoderTick(let delta):
            // Rotary acceleration integration
            let pos = rotaryIntegrator.integrate(ticks: delta, portId: binding.sourcePortId, profile: binding.profile)
            conditionedValue = BallisticsEngine.evaluate(input: pos, profile: binding.profile)

        case .digital(let isDown):
            conditionedValue = isDown ? 1.0 : 0.0

        case .raw14Bit(let raw14):
            let norm = Float(raw14) / 16383.0
            guard let filtered = signalConditioner.process(raw: norm, portId: binding.sourcePortId, profile: binding.profile) else {
                return
            }
            conditionedValue = BallisticsEngine.evaluate(input: filtered, profile: binding.profile)

        case .xyCoordinate(let x, _):
            guard let filtered = signalConditioner.process(raw: x, portId: binding.sourcePortId, profile: binding.profile) else {
                return
            }
            conditionedValue = BallisticsEngine.evaluate(input: filtered, profile: binding.profile)
        }

        // Dispatch Modulation
        dispatchToTarget(target: binding.target, value: conditionedValue, bindingId: binding.id)
    }

    private func dispatchToTarget(target: ControlTarget, value: Float, bindingId: BindingID) {
        switch target {
        case .audio, .visual:
            modulationBridge.dispatchModulation(target: target, value: value)

        case .backgroundProcess(let pid, let action):
            syntheticInjector.executeAction(pid: pid, action: action)

        case .hardwareFeedback(let fbTarget):
            feedbackController.sendFeedback(target: fbTarget, value: value)

        case .virtualOutput(let vOut):
            switch vOut {
            case .virtualMidiCC(let ch, let cc):
                let val7 = UInt8(max(0.0, min(1.0, value)) * 127.0)
                virtualMidiPublisher.sendControlChange(channel: ch, ccNumber: cc, value: val7)
            default:
                break
            }
        }

        ControlEventBus.shared.emit(.signalModulated(bindingId: bindingId, target: target, value: value))
    }
}
