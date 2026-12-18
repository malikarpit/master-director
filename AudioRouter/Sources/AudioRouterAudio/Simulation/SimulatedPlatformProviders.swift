import Foundation
import AudioRouterCore
import AudioRouterPlatform

// MARK: - Simulated Device Provider

/// Fully in-memory device discovery provider conforming to `DeviceProviding`.
///
/// Enables dynamic hotplugging, clock domain changes, alive/dead state toggling, and
/// default device switching without platform Core Audio dependencies.
public final class SimulatedDeviceProvider: DeviceProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var devices: [DeviceUID: DeviceRecord] = [:]
    private var defaultUID: DeviceUID?
    private var continuations: [UUID: AsyncStream<[DeviceRecord]>.Continuation] = [:]
    private let failureInjector: SimulationFailureInjector?

    public init(
        initialDevices: [DeviceRecord] = [],
        defaultUID: DeviceUID? = nil,
        failureInjector: SimulationFailureInjector? = nil
    ) {
        self.failureInjector = failureInjector
        self.defaultUID = defaultUID
        for dev in initialDevices {
            self.devices[dev.uid] = dev
        }
    }

    // ── DeviceProviding Protocol ──

    public func observeDevices() async -> AsyncStream<[DeviceRecord]> {
        let id = UUID()
        return AsyncStream { continuation in
            lock.withLock {
                self.continuations[id] = continuation
                continuation.yield(Array(self.devices.values))
            }
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.withLock {
                    _ = self.continuations.removeValue(forKey: id)
                }
            }
        }
    }

    public func currentDevices() async -> [DeviceRecord] {
        lock.withLock { Array(devices.values) }
    }

    public func device(for uid: DeviceUID) async -> DeviceRecord? {
        if let failureInjector {
            if await failureInjector.shouldFail(.resourceExhaustion(limitType: .maxAggregateDevices)) != nil {
                return nil
            }
            if await failureInjector.shouldFail(.deviceBinding(deviceUID: uid.rawValue)) != nil {
                return nil
            }
        }
        return lock.withLock { devices[uid] }
    }

    public func defaultOutputDeviceUID() async -> DeviceUID? {
        lock.withLock {
            if let defaultUID, devices[defaultUID] != nil {
                return defaultUID
            }
            return devices.values.first(where: { $0.direction == .output })?.uid
        }
    }

    // ── Dynamic Simulation Control APIs ──

    /// Simulates physical attachment or hotplug of an audio device.
    public func attachDevice(_ device: DeviceRecord) {
        let listeners: [AsyncStream<[DeviceRecord]>.Continuation] = lock.withLock {
            devices[device.uid] = device
            if defaultUID == nil && device.direction == .output {
                defaultUID = device.uid
            }
            return Array(continuations.values)
        }
        let list = lock.withLock { Array(devices.values) }
        for listener in listeners {
            listener.yield(list)
        }
    }

    /// Simulates physical disconnection or unplug of an audio device.
    public func detachDevice(uid: DeviceUID) {
        let (listeners, changed): ([AsyncStream<[DeviceRecord]>.Continuation], Bool) = lock.withLock {
            guard devices.removeValue(forKey: uid) != nil else {
                return ([], false)
            }
            if defaultUID == uid {
                defaultUID = devices.values.first(where: { $0.direction == .output })?.uid
            }
            return (Array(continuations.values), true)
        }
        guard changed else { return }
        let list = lock.withLock { Array(devices.values) }
        for listener in listeners {
            listener.yield(list)
        }
    }

    /// Simulates an audio device hardware stall or sleep mode without unregistering it.
    public func setDeviceAlive(uid: DeviceUID, isAlive: Bool) {
        let listeners: [AsyncStream<[DeviceRecord]>.Continuation] = lock.withLock {
            if var dev = devices[uid] {
                dev.isAlive = isAlive
                devices[uid] = dev
            }
            return Array(continuations.values)
        }
        let list = lock.withLock { Array(devices.values) }
        for listener in listeners {
            listener.yield(list)
        }
    }

    /// Simulates changing the system default output device.
    public func setDefaultOutputDevice(uid: DeviceUID?) {
        lock.withLock {
            self.defaultUID = uid
        }
    }

    /// Simulates hardware sample rate, channel format, and clock domain reconfiguration.
    public func configureClock(uid: DeviceUID, sampleRate: Double, channelCount: Int, clockDomain: UInt32? = nil) {
        let listeners: [AsyncStream<[DeviceRecord]>.Continuation] = lock.withLock {
            if var dev = devices[uid] {
                dev.nominalSampleRate = sampleRate
                dev.outputChannelCount = channelCount
                if let clockDomain {
                    dev.clockDomain = clockDomain
                }
                devices[uid] = dev
            }
            return Array(continuations.values)
        }
        let list = lock.withLock { Array(devices.values) }
        for listener in listeners {
            listener.yield(list)
        }
    }

    /// In-place reconfiguration of device format, clock domain, and buffer/latency metrics.
    public func configureDeviceFormat(
        uid: DeviceUID,
        sampleRate: Double? = nil,
        channelCount: Int? = nil,
        clockDomain: UInt32? = nil,
        bufferFrameSize: UInt32? = nil,
        latency: UInt32? = nil,
        safetyOffset: UInt32? = nil
    ) {
        let listeners: [AsyncStream<[DeviceRecord]>.Continuation] = lock.withLock {
            if var dev = devices[uid] {
                if let sampleRate { dev.nominalSampleRate = sampleRate }
                if let channelCount { dev.outputChannelCount = channelCount }
                if let clockDomain { dev.clockDomain = clockDomain }
                if let bufferFrameSize { dev.bufferFrameSize = bufferFrameSize }
                if let latency { dev.latency = latency }
                if let safetyOffset { dev.safetyOffset = safetyOffset }
                devices[uid] = dev
            }
            return Array(continuations.values)
        }
        let list = lock.withLock { Array(devices.values) }
        for listener in listeners {
            listener.yield(list)
        }
    }
}

// MARK: - Simulated Process Provider

/// In-memory process and application lifecycle provider conforming to `ProcessProviding`.
///
/// Enables simulating application launches, terminations, PID rebinding on restart, and
/// audio activity toggling without OS process management APIs.
public final class SimulatedProcessProvider: ProcessProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var processes: [pid_t: ProcessRecord] = [:]
    private var applicationsList: [String: ApplicationIdentity] = [:]
    private var continuations: [UUID: AsyncStream<[ProcessRecord]>.Continuation] = [:]

    public init(
        initialApplications: [ApplicationIdentity] = []
    ) {
        for app in initialApplications {
            self.applicationsList[app.bundleID.rawValue] = app
            for proc in app.processInstances {
                self.processes[proc.pid] = proc
            }
        }
    }

    // ── ProcessProviding Protocol ──

    public func observeProcesses() async -> AsyncStream<[ProcessRecord]> {
        let id = UUID()
        return AsyncStream { continuation in
            lock.withLock {
                self.continuations[id] = continuation
                continuation.yield(Array(self.processes.values))
            }
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.withLock {
                    _ = self.continuations.removeValue(forKey: id)
                }
            }
        }
    }

    public func currentProcesses() async -> [ProcessRecord] {
        lock.withLock { Array(processes.values) }
    }

    public func process(for pid: pid_t) async -> ProcessRecord? {
        lock.withLock { processes[pid] }
    }

    public func applications() async -> [ApplicationIdentity] {
        lock.withLock { Array(applicationsList.values) }
    }

    // ── Dynamic Simulation Control APIs ──

    /// Simulates launching an application with a running audio process.
    public func launchApplication(
        bundleID: String,
        displayName: String,
        pid: pid_t,
        objectID: PlatformObjectHandle = 1001,
        isAudioActive: Bool = true
    ) {
        let listeners: [AsyncStream<[ProcessRecord]>.Continuation] = lock.withLock {
            let proc = ProcessRecord(
                processObjectID: objectID,
                pid: pid,
                bundleID: BundleID(bundleID),
                isRunning: isAudioActive
            )
            processes[pid] = proc

            let app = ApplicationIdentity(
                bundleID: BundleID(bundleID),
                displayName: displayName,
                processInstances: [proc]
            )
            applicationsList[bundleID] = app
            return Array(continuations.values)
        }
        let list = lock.withLock { Array(processes.values) }
        for listener in listeners {
            listener.yield(list)
        }
    }

    /// Simulates application exit or crash.
    public func terminateApplication(bundleID: String) {
        let (listeners, changed): ([AsyncStream<[ProcessRecord]>.Continuation], Bool) = lock.withLock {
            guard let existing = applicationsList.removeValue(forKey: bundleID) else {
                return ([], false)
            }
            for proc in existing.processInstances {
                processes.removeValue(forKey: proc.pid)
            }
            return (Array(continuations.values), true)
        }
        guard changed else { return }
        let list = lock.withLock { Array(processes.values) }
        for listener in listeners {
            listener.yield(list)
        }
    }

    /// Simulates application relaunch with a newly assigned OS PID.
    ///
    /// Validates PID rebinding and intent preservation across app restarts.
    public func relaunchApplication(
        bundleID: String,
        newPID: pid_t,
        newObjectID: PlatformObjectHandle = 1002
    ) {
        let displayName = lock.withLock { applicationsList[bundleID]?.displayName ?? bundleID }
        terminateApplication(bundleID: bundleID)
        launchApplication(
            bundleID: bundleID,
            displayName: displayName,
            pid: newPID,
            objectID: newObjectID,
            isAudioActive: true
        )
    }

    /// Toggles audio activity for an application without terminating its process.
    public func setAudioActive(bundleID: String, isAudioActive: Bool) {
        lock.withLock {
            if let existing = applicationsList[bundleID] {
                let updatedProcs = existing.processInstances.map { proc in
                    ProcessRecord(
                        processObjectID: proc.processObjectID,
                        pid: proc.pid,
                        bundleID: proc.bundleID,
                        isRunning: isAudioActive
                    )
                }
                for proc in updatedProcs {
                    processes[proc.pid] = proc
                }
                let updated = ApplicationIdentity(
                    bundleID: existing.bundleID,
                    displayName: existing.displayName,
                    processInstances: updatedProcs
                )
                applicationsList[bundleID] = updated
            }
        }
    }
}

// MARK: - Simulated Capture Provider

/// In-memory process tap capture provider conforming to `CaptureProviding`.
///
/// Tracks tap allocation, prevents leaks, and supports systematic failure injection.
public final class SimulatedCaptureProvider: CaptureProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var activeTaps: Set<TapHandle> = []
    private var nextObjectID: PlatformObjectHandle = 50000
    private let failureInjector: SimulationFailureInjector?

    public init(failureInjector: SimulationFailureInjector? = nil) {
        self.failureInjector = failureInjector
    }

    public func createTap(
        processObjectID: PlatformObjectHandle,
        name: String,
        muteSource: Bool
    ) async throws -> TapHandle {
        if let failureInjector {
            if let err = await failureInjector.shouldFail(.resourceExhaustion(limitType: .maxProcessTaps)) {
                throw err
            }
            if let err = await failureInjector.allocateResource(.maxProcessTaps, count: 1) {
                throw err
            }
            if let err = await failureInjector.shouldFail(.resourceExhaustion(limitType: .machPortStarvation)) {
                throw err
            }
            if let err = await failureInjector.allocateResource(.machPortStarvation, count: 1) {
                throw err
            }
            if let err = await failureInjector.shouldFail(.tapCreation(processObjectID: processObjectID)) {
                throw err
            }
        }

        return lock.withLock {
            nextObjectID = nextObjectID + 1
            let handle = TapHandle(
                tapObjectID: nextObjectID,
                tapUID: "simulated-tap-\(processObjectID)-\(nextObjectID)"
            )
            activeTaps.insert(handle)
            return handle
        }
    }

    public func destroyTap(_ handle: TapHandle) async throws {
        if let failureInjector {
            await failureInjector.releaseResource(.maxProcessTaps, count: 1)
            await failureInjector.releaseResource(.machPortStarvation, count: 1)
        }
        lock.withLock {
            _ = activeTaps.remove(handle)
        }
    }

    /// Current count of active, un-destroyed tap handles.
    public var activeTapCount: Int {
        lock.withLock { activeTaps.count }
    }

    /// Checks if a specific tap handle is currently active.
    public func isTapActive(_ handle: TapHandle) -> Bool {
        lock.withLock { activeTaps.contains(handle) }
    }

    /// Destroys all active taps (useful for test cleanup assertion).
    public func destroyAll() {
        lock.withLock { activeTaps.removeAll() }
    }
}
