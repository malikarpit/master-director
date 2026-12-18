import Foundation
import AudioRouterCore
import AudioRouterPlatform

// MARK: - Simulated Failure Injection Modes

/// Configurable failure injection modes for deterministic simulation testing.
public enum SimulatedFailureMode: Sendable, Equatable {
    case none
    case failApply(message: String = "Injected simulation apply failure")
    case failRouteStart(routeID: RouteID)
    case failRouteStop(routeID: RouteID)
    case failRouteStartAndStop(startFailRouteID: RouteID, stopFailRouteID: RouteID)
}

// MARK: - Simulated Route Executor

/// In-memory route executor conforming to `RouteExecuting`.
///
/// Provides thread-safe state management, dynamic configuration updates, and live
/// sample-accurate `MeterReading` streams without platform Core Audio dependencies.
public final class SimulatedRouteExecutor: RouteExecuting, @unchecked Sendable {
    public let routeID: RouteID
    public let processObjectID: PlatformObjectHandle
    public let outputDevice: DeviceRecord
    public let sourceFormat: AudioFormatDescriptor
    public let destinationFormat: AudioFormatDescriptor
    public let isClockCompensationActive: Bool
    public var shouldFailStop: Bool = false
    public var shouldFailUpdateConfig: Bool = false
    public var shouldFailStart: Bool = false

    private let lock = NSLock()
    private var _state: RouteActualState
    private var _configuration: RouteConfiguration
    private var _callbackCount: UInt64 = 0
    private var _framesProcessed: UInt64 = 0
    private var _latestPeak: Float = 0
    private var _latestRMS: Float = 0
    private var _latestReading: MeterReading = MeterReading()
    private var meterContinuations: [UUID: AsyncStream<MeterReading>.Continuation] = [:]

    public init(
        routeID: RouteID,
        processObjectID: PlatformObjectHandle,
        outputDevice: DeviceRecord,
        sourceFormat: AudioFormatDescriptor = .standardProcessing,
        destinationFormat: AudioFormatDescriptor? = nil,
        configuration: RouteConfiguration
    ) {
        self.routeID = routeID
        self.processObjectID = processObjectID
        self.outputDevice = outputDevice
        self.sourceFormat = sourceFormat
        let effectiveDest = destinationFormat ?? outputDevice.outputFormat
        self.destinationFormat = effectiveDest
        self.isClockCompensationActive = sourceFormat.hasDifferingClockDomain(from: effectiveDest)
        self._configuration = configuration
        self._state = .idle
    }

    public var state: RouteActualState {
        get async {
            lock.withLock { _state }
        }
    }

    public var configuration: RouteConfiguration {
        lock.withLock { _configuration }
    }

    public func updateConfiguration(_ config: RouteConfiguration) throws {
        if shouldFailUpdateConfig {
            throw AudioRouterError.executionFailed("Simulated config update failure for \(routeID)")
        }
        guard config.gain.isFinite, (0...2).contains(config.gain) else {
            throw AudioRouterError.graphValidationError(.invalidRouteParameters(routeID))
        }
        guard config.pan.isFinite, (-1...1).contains(config.pan) else {
            throw AudioRouterError.graphValidationError(.invalidRouteParameters(routeID))
        }
        lock.withLock { self._configuration = config }
    }

    public func start() async throws {
        if shouldFailStart {
            throw AudioRouterError.executionFailed("Simulated route start failure for \(routeID)")
        }
        lock.withLock { self._state = .running }
    }

    public func stop() async throws {
        if shouldFailStop {
            throw AudioRouterError.executionFailed("Simulated route stop failure for \(routeID)")
        }
        let continuations: [AsyncStream<MeterReading>.Continuation] = lock.withLock {
            self._state = .stopped
            let conts = Array(self.meterContinuations.values)
            self.meterContinuations.removeAll()
            return conts
        }
        for continuation in continuations {
            continuation.finish()
        }
    }

    public func recordMetrics(peak: Float, rms: Float, frames: Int, isClipping: Bool = false, clippedSamples: UInt64 = 0) {
        let (reading, continuations): (MeterReading, [AsyncStream<MeterReading>.Continuation]) = lock.withLock {
            self._callbackCount += 1
            self._framesProcessed += UInt64(frames)
            self._latestPeak = peak
            self._latestRMS = rms
            let r = MeterReading(
                peakLinear: peak,
                rmsLinear: rms,
                callbackCount: self._callbackCount,
                framesProcessed: self._framesProcessed,
                isClipping: isClipping,
                clippedSampleCount: clippedSamples
            )
            self._latestReading = r
            return (r, Array(self.meterContinuations.values))
        }

        for continuation in continuations {
            continuation.yield(reading)
        }
    }

    public func currentMeterReading() -> MeterReading {
        lock.withLock { _latestReading }
    }

    public func observeMetering() async -> AsyncStream<MeterReading> {
        let id = UUID()
        return AsyncStream { continuation in
            self.lock.withLock {
                self.meterContinuations[id] = continuation
            }

            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.withLock {
                    _ = self.meterContinuations.removeValue(forKey: id)
                }
            }
        }
    }
}

// MARK: - Simulated Audio Runtime

/// Fully in-memory, sample-accurate execution runtime conforming to `AudioRuntimeControlling`.
///
/// Allows arbitrary multi-route topologies to be compiled, ticked, and inspected without
/// requiring physical audio hardware or system audio recording permissions.
public actor SimulatedAudioRuntime: AudioRuntimeControlling {
    private var currentPlan: ExecutionPlan?
    private var activeExecutors: [RouteID: SimulatedRouteExecutor] = [:]
    private var sourceBuffers: [SourceID: DeterministicAudioBuffer] = [:]
    private var destinationOutputs: [DestinationID: DeterministicAudioBuffer] = [:]
    private let failureInjector: SimulationFailureInjector?

    public var sampleRate: Double
    public var bufferSize: Int
    public private(set) var tickCount: UInt64 = 0
    public var failureMode: SimulatedFailureMode = .none
    /// When true, `safetyPolicy` from the plan is enforced authoritatively at the destination boundary.
    /// When false (`isDiagnosticUnsafeMode = true`), `.passthrough` is used so tests can observe
    /// unclipped values. This is the only supported way to bypass the safety policy.
    public var isDiagnosticUnsafeMode: Bool = false
    /// Convenience accessor. Setting to `false` enables diagnostic unsafe mode; `true` enforces plan policy.
    public var isLimiterEnabled: Bool {
        get { !isDiagnosticUnsafeMode }
        set { isDiagnosticUnsafeMode = !newValue }
    }

    public var safetyPolicy: OutputSafetyPolicy = .limiter
    public private(set) var isDegraded: Bool = false
    private var destinationMeters: [DestinationID: MeterReading] = [:]
    private var customSchedulingQuanta: [DestinationID: Int] = [:]
    private var destinationCycles: [DestinationID: Int] = [:]
    private var destinationUnderrunCounts: [DestinationID: Int] = [:]
    public var allowsSourceBufferLooping: Bool = true
    private var routeSubDAGs: [RouteID: (nodes: [NodeID: GraphNode], connections: [DAGConnection])] = [:]

    public init(
        sampleRate: Double = 48000.0,
        bufferSize: Int = 512,
        isLimiterEnabled: Bool = true,
        safetyPolicy: OutputSafetyPolicy = .limiter,
        failureInjector: SimulationFailureInjector? = nil
    ) {
        self.sampleRate = sampleRate
        self.bufferSize = bufferSize
        self.safetyPolicy = safetyPolicy
        self.failureInjector = failureInjector
        // isLimiterEnabled=false means diagnostic unsafe mode (allows clipping observation)
        self.isDiagnosticUnsafeMode = !isLimiterEnabled
    }


    private var startupErrors: [RouteID: String] = [:]

    // ── AudioRuntimeControlling Conformance ──

    public func startupError(for routeID: RouteID) -> String? {
        startupErrors[routeID]
    }

    private func requiresRestart(from oldSpec: RouteExecutionSpec, to newSpec: RouteExecutionSpec) -> Bool {
        oldSpec.processObjectID != newSpec.processObjectID ||
        oldSpec.outputDevice.objectID != newSpec.outputDevice.objectID ||
        oldSpec.sourceFormat != newSpec.sourceFormat ||
        oldSpec.destinationFormat != newSpec.destinationFormat
    }

    public func apply(_ plan: ExecutionPlan) async throws {
        if case .failApply(let msg) = failureMode {
            throw AudioRouterError.executionFailed(msg)
        }

        if let failureInjector {
            if let failure = await failureInjector.shouldFail(.runtimeApply(planID: plan.id)) {
                throw failure
            }
            if let failure = await failureInjector.shouldFail(.resourceExhaustion(limitType: .machPortStarvation)) {
                throw failure
            }
            if let failure = await failureInjector.shouldFail(.resourceExhaustion(limitType: .bufferMemoryExhausted)) {
                throw failure
            }
            if let failure = await failureInjector.shouldFail(.resourceExhaustion(limitType: .maxAggregateDevices)) {
                throw failure
            }
            // P2-015: Release previous plan's allocations before allocating for the new plan.
            // This makes plan-replacement within the same quota safe (1 dest → 1 dest succeeds).
            if let prevPlan = currentPlan {
                await failureInjector.releaseResource(.bufferMemoryExhausted, count: prevPlan.routes.count)
                await failureInjector.releaseResource(.machPortStarvation, count: prevPlan.sourceBindings.count)
                await failureInjector.releaseResource(.maxAggregateDevices, count: prevPlan.destinationBindings.count)
            }
            // Allocate for the new plan. On error, restore previous plan's allocations and throw.
            var allocatedBuffer = false
            var allocatedPorts = false
            if let failure = await failureInjector.allocateResource(.bufferMemoryExhausted, count: plan.routes.count) {
                if let prevPlan = currentPlan {
                    await failureInjector.releaseResource(.bufferMemoryExhausted, count: plan.routes.count)
                    _ = await failureInjector.allocateResource(.bufferMemoryExhausted, count: prevPlan.routes.count)
                    _ = await failureInjector.allocateResource(.machPortStarvation, count: prevPlan.sourceBindings.count)
                    _ = await failureInjector.allocateResource(.maxAggregateDevices, count: prevPlan.destinationBindings.count)
                }
                throw failure
            }
            allocatedBuffer = true
            if let failure = await failureInjector.allocateResource(.machPortStarvation, count: plan.sourceBindings.count) {
                if allocatedBuffer { await failureInjector.releaseResource(.bufferMemoryExhausted, count: plan.routes.count) }
                if let prevPlan = currentPlan {
                    _ = await failureInjector.allocateResource(.bufferMemoryExhausted, count: prevPlan.routes.count)
                    _ = await failureInjector.allocateResource(.machPortStarvation, count: prevPlan.sourceBindings.count)
                    _ = await failureInjector.allocateResource(.maxAggregateDevices, count: prevPlan.destinationBindings.count)
                }
                throw failure
            }
            allocatedPorts = true
            // Aggregate device quota — one per unique destination binding.
            if let failure = await failureInjector.allocateResource(.maxAggregateDevices, count: plan.destinationBindings.count) {
                if allocatedBuffer { await failureInjector.releaseResource(.bufferMemoryExhausted, count: plan.routes.count) }
                if allocatedPorts { await failureInjector.releaseResource(.machPortStarvation, count: plan.sourceBindings.count) }
                if let prevPlan = currentPlan {
                    _ = await failureInjector.allocateResource(.bufferMemoryExhausted, count: prevPlan.routes.count)
                    _ = await failureInjector.allocateResource(.machPortStarvation, count: prevPlan.sourceBindings.count)
                    _ = await failureInjector.allocateResource(.maxAggregateDevices, count: prevPlan.destinationBindings.count)
                }
                throw failure
            }
        }

        let diff = ExecutionPlanDiff.compute(from: currentPlan, to: plan)

        let previousPlan = self.currentPlan
        let previousExecutors = self.activeExecutors
        let previousErrors = self.startupErrors

        var stagedExecutors = self.activeExecutors
        var newlyStartedExecutors: [RouteID: SimulatedRouteExecutor] = [:]
        var stoppedOldExecutors: [RouteID: SimulatedRouteExecutor] = [:]
        var inPlaceUpdatedRoutes: [RouteID: RouteConfiguration] = [:]
        var failedStartupCleanupExecutors: [RouteID: SimulatedRouteExecutor] = [:]
        var startupCompensationErrors: [RouteID: String] = [:]

        do {
            // 1. Updated routes requiring restart
            for spec in diff.updated {
                guard let oldSpec = currentPlan?.routes.first(where: { $0.routeID == spec.routeID }) else {
                    continue
                }

                if requiresRestart(from: oldSpec, to: spec) {
                    if let oldExecutor = stagedExecutors[spec.routeID] {
                        if case .failRouteStop(let failingRouteID) = failureMode, spec.routeID == failingRouteID {
                            oldExecutor.shouldFailStop = true
                        }
                        do {
                            try await oldExecutor.stop()
                        } catch {
                            startupErrors[spec.routeID] = "Stop failed: \(error.localizedDescription)"
                            throw error
                        }
                        stagedExecutors.removeValue(forKey: spec.routeID)
                        stoppedOldExecutors[spec.routeID] = oldExecutor
                    }

                    let newExecutor = SimulatedRouteExecutor(
                        routeID: spec.routeID,
                        processObjectID: spec.processObjectID,
                        outputDevice: spec.outputDevice,
                        sourceFormat: spec.sourceFormat,
                        destinationFormat: spec.destinationFormat,
                        configuration: spec.configuration
                    )
                    try await startAndTrackExecutor(
                        newExecutor,
                        for: spec.routeID,
                        isUpdated: true,
                        newlyStartedExecutors: &newlyStartedExecutors,
                        stagedExecutors: &stagedExecutors,
                        failedStartupCleanupExecutors: &failedStartupCleanupExecutors,
                        startupCompensationErrors: &startupCompensationErrors
                    )
                } else if let executor = stagedExecutors[spec.routeID] {
                    inPlaceUpdatedRoutes[spec.routeID] = oldSpec.configuration
                    try executor.updateConfiguration(spec.configuration)
                }
            }

            // 2. Added routes
            for spec in diff.added {
                let newExecutor = SimulatedRouteExecutor(
                    routeID: spec.routeID,
                    processObjectID: spec.processObjectID,
                    outputDevice: spec.outputDevice,
                    sourceFormat: spec.sourceFormat,
                    destinationFormat: spec.destinationFormat,
                    configuration: spec.configuration
                )
                try await startAndTrackExecutor(
                    newExecutor,
                    for: spec.routeID,
                    isUpdated: false,
                    newlyStartedExecutors: &newlyStartedExecutors,
                    stagedExecutors: &stagedExecutors,
                    failedStartupCleanupExecutors: &failedStartupCleanupExecutors,
                    startupCompensationErrors: &startupCompensationErrors
                )
            }

            // 3. Removed routes (safely stop after all added/updated routes succeed)
            for spec in diff.removed {
                startupErrors.removeValue(forKey: spec.routeID)
                if let oldExecutor = stagedExecutors[spec.routeID] {
                    if case .failRouteStop(let failingRouteID) = failureMode, spec.routeID == failingRouteID {
                        oldExecutor.shouldFailStop = true
                    }
                    do {
                        try await oldExecutor.stop()
                    } catch {
                        startupErrors[spec.routeID] = "Stop failed: \(error.localizedDescription)"
                        throw error
                    }
                    stagedExecutors.removeValue(forKey: spec.routeID)
                    stoppedOldExecutors[spec.routeID] = oldExecutor
                }
            }

            // 4. Commit transaction
            self.activeExecutors = stagedExecutors
            self.currentPlan = plan
            self.safetyPolicy = plan.safetyPolicy
            for routeID in stagedExecutors.keys {
                self.startupErrors.removeValue(forKey: routeID)
            }
            if self.startupErrors.isEmpty {
                self.isDegraded = false
            }

            // Cache reachable sub-DAGs for intermediate route metering (P2-019)
            var newSubDAGs: [RouteID: (nodes: [NodeID: GraphNode], connections: [DAGConnection])] = [:]
            for spec in plan.routes {
                if let sourceID = plan.sourceBindings.first(where: { $0.processObjectID == spec.processObjectID })?.sourceID,
                   let destID = plan.destinationBindings.first(where: { $0.deviceUID == spec.outputDevice.uid.rawValue })?.destinationID {
                    let sNodeID = NodeID(rawValue: sourceID.rawValue)
                    let dNodeID = NodeID(rawValue: destID.rawValue)
                    newSubDAGs[spec.routeID] = Self.computeSubDAG(
                        from: sNodeID,
                        to: dNodeID,
                        nodes: plan.nodes,
                        connections: plan.connections
                    )
                }
            }
            self.routeSubDAGs = newSubDAGs
        } catch {
            // P2-015: Release newly allocated resources and restore previous plan's allocations on rollback.
            if let failureInjector {
                await failureInjector.releaseResource(.bufferMemoryExhausted, count: plan.routes.count)
                await failureInjector.releaseResource(.machPortStarvation, count: plan.sourceBindings.count)
                await failureInjector.releaseResource(.maxAggregateDevices, count: plan.destinationBindings.count)
                // Restore previous plan's allocations (they were released upfront before new allocation).
                if let prevPlan = currentPlan {
                    _ = await failureInjector.allocateResource(.bufferMemoryExhausted, count: prevPlan.routes.count)
                    _ = await failureInjector.allocateResource(.machPortStarvation, count: prevPlan.sourceBindings.count)
                    _ = await failureInjector.allocateResource(.maxAggregateDevices, count: prevPlan.destinationBindings.count)
                }
            }
            var compensationFailed = false
            var restoredExecutors = previousExecutors
            var rollbackErrors = previousErrors
            for (routeID, err) in startupErrors {
                rollbackErrors[routeID] = err
            }

            // Retain any executor whose start failed and subsequent cleanup stop also failed
            for (routeID, unstoppedExec) in failedStartupCleanupExecutors {
                compensationFailed = true
                self.isDegraded = true
                restoredExecutors[routeID] = unstoppedExec
                rollbackErrors[routeID] = startupCompensationErrors[routeID] ?? "Startup stop cleanup failed"
            }

            // Rollback newly started executors
            for (routeID, newExecutor) in newlyStartedExecutors {
                switch failureMode {
                case .failRouteStop(let failingRouteID),
                     .failRouteStartAndStop(_, let failingRouteID):
                    if routeID == failingRouteID {
                        newExecutor.shouldFailStop = true
                    }
                default:
                    break
                }
                do {
                    try await newExecutor.stop()
                } catch {
                    compensationFailed = true
                    self.isDegraded = true
                    rollbackErrors[routeID] = "Rollback failed to stop newly started executor: \(error.localizedDescription)"
                    restoredExecutors[routeID] = newExecutor
                }
            }

            // Revert in-place updated configurations
            for (routeID, oldConfig) in inPlaceUpdatedRoutes {
                if let exec = previousExecutors[routeID] {
                    do {
                        try exec.updateConfiguration(oldConfig)
                    } catch {
                        compensationFailed = true
                        self.isDegraded = true
                        rollbackErrors[routeID] = "Rollback failed to revert configuration: \(error.localizedDescription)"
                    }
                }
            }

            // Restart stopped old executors
            for (routeID, oldExecutor) in stoppedOldExecutors {
                oldExecutor.shouldFailStop = false
                do {
                    try await oldExecutor.start()
                } catch {
                    compensationFailed = true
                    restoredExecutors.removeValue(forKey: routeID)
                    rollbackErrors[routeID] = "Rollback restart failed: \(error.localizedDescription)"
                    self.isDegraded = true
                }
            }

            // Restore previous state snapshot
            self.activeExecutors = restoredExecutors
            self.startupErrors = rollbackErrors

            if compensationFailed {
                self.isDegraded = true
                self.currentPlan = nil
                let combined = "Apply failed (\(error.localizedDescription)) and rollback compensation failed: \(rollbackErrors.values.joined(separator: "; "))"
                throw AudioRouterError.executionFailed(combined)
            } else {
                self.currentPlan = previousPlan
                throw error
            }
        }
    }

    public func stopAll() async {
        var unstoppedExecutors: [RouteID: SimulatedRouteExecutor] = [:]
        for (routeID, executor) in activeExecutors {
            if case .failRouteStop(let failingID) = failureMode, routeID == failingID {
                executor.shouldFailStop = true
            }
            do {
                try await executor.stop()
                startupErrors.removeValue(forKey: routeID)
            } catch {
                startupErrors[routeID] = "Stop failed: \(error.localizedDescription)"
                unstoppedExecutors[routeID] = executor
                isDegraded = true
            }
        }
        activeExecutors = unstoppedExecutors
        if unstoppedExecutors.isEmpty {
            // P2-015: Release all resource quotas allocated for this plan.
            if let failureInjector, let plan = currentPlan {
                await failureInjector.releaseResource(.bufferMemoryExhausted, count: plan.routes.count)
                await failureInjector.releaseResource(.machPortStarvation, count: plan.sourceBindings.count)
                await failureInjector.releaseResource(.maxAggregateDevices, count: plan.destinationBindings.count)
            }
            isDegraded = false
            currentPlan = nil
        }
    }

    public func executor(for routeID: RouteID) -> (any RouteExecuting)? {
        activeExecutors[routeID]
    }

    public func routeStatus(for routeID: RouteID) async -> RouteRuntimeStatus? {
        if let err = startupErrors[routeID] {
            return .failed(error: err, failureCode: .backendUnavailable)
        }
        guard let executor = activeExecutors[routeID] else { return nil }
        let st = await executor.state
        switch st {
        case .running:
            return .running(backend: .simulated)
        case .starting:
            return .starting(backend: .simulated)
        case .error:
            return .failed(error: "Simulated executor entered error state", failureCode: .backendUnavailable)
        default:
            return .stopped
        }
    }

    public var activeExecutorCount: Int {
        activeExecutors.count
    }

    /// Whether active clock drift compensation is currently engaged for this route.
    public func isClockCompensationActive(for routeID: RouteID) -> Bool {
        activeExecutors[routeID]?.isClockCompensationActive ?? false
    }

    // ── Simulation Environment & Buffer APIs ──

    public func setSourceBuffer(sourceID: SourceID, buffer: DeterministicAudioBuffer) {
        self.sourceBuffers[sourceID] = buffer
    }

    public func capturedOutput(for destinationID: DestinationID) -> DeterministicAudioBuffer? {
        destinationOutputs[destinationID]
    }

    public func clearCapturedOutputs() {
        destinationOutputs.removeAll()
        destinationMeters.removeAll()
        destinationCycles.removeAll()
        destinationUnderrunCounts.removeAll()
    }

    public func setSchedulingQuantum(for destinationID: DestinationID, quantum: Int) {
        customSchedulingQuanta[destinationID] = max(1, quantum)
    }

    public func schedulingQuantum(for destinationID: DestinationID) -> Int {
        if let custom = customSchedulingQuanta[destinationID] {
            return custom
        }
        if let plan = currentPlan,
           let binding = plan.destinationBindings.first(where: { $0.destinationID == destinationID }),
           let spec = plan.routes.first(where: { $0.outputDevice.uid.rawValue == binding.deviceUID }),
           spec.outputDevice.bufferFrameSize > 0 {
            return Int(spec.outputDevice.bufferFrameSize)
        }
        return bufferSize
    }

    public func quantumCyclesExecuted(for destinationID: DestinationID) -> Int {
        destinationCycles[destinationID] ?? 0
    }

    public func underrunCount(for destinationID: DestinationID) -> Int {
        destinationUnderrunCounts[destinationID] ?? 0
    }

    public func setAllowsSourceBufferLooping(_ allows: Bool) {
        self.allowsSourceBufferLooping = allows
    }

    /// Returns the post-safety bus meter reading for a specific destination.
    public func destinationMeter(for destinationID: DestinationID) -> MeterReading? {
        destinationMeters[destinationID]
    }

    /// Returns the last per-route meter reading as captured in `tick()`.
    /// P2-014: Reflects the fully processed signal (including bus/processor/channel-map gains).
    public func routeMeter(for routeID: RouteID) -> MeterReading? {
        activeExecutors[routeID]?.currentMeterReading()
    }

    public func setFailureMode(_ mode: SimulatedFailureMode) {
        self.failureMode = mode
    }

    public func setDiagnosticUnsafeMode(_ enabled: Bool) {
        self.isDiagnosticUnsafeMode = enabled
    }

    public func setLimiterEnabled(_ enabled: Bool) {
        self.isLimiterEnabled = enabled
    }

    public func activePlan() -> ExecutionPlan? {
        currentPlan
    }

    // ── Discrete Tick Engine ──

    /// Advances the simulation by exactly one buffer tick of `frameCount` length.
    @discardableResult
    public func tick(frameCount: Int? = nil) async throws -> [DestinationID: DeterministicAudioBuffer] {
        guard let plan = currentPlan, (!plan.routes.isEmpty || !plan.connections.isEmpty) else {
            return [:]
        }

        let frames = frameCount ?? bufferSize
        var tickRendered: [DestinationID: DeterministicAudioBuffer] = [:]

        // Build source map for this tick (length = frames)
        var sourcesForTick: [SourceID: DeterministicAudioBuffer] = [:]
        for binding in plan.sourceBindings {
            if let existing = sourceBuffers[binding.sourceID] {
                let offset = Int(tickCount) * frames
                if offset + frames <= existing.frameCount {
                    sourcesForTick[binding.sourceID] = existing.subBuffer(from: offset, frameCount: frames)
                } else if allowsSourceBufferLooping {
                    let loopedOffset = offset % max(1, existing.frameCount)
                    sourcesForTick[binding.sourceID] = existing.subBuffer(from: loopedOffset, frameCount: frames)
                } else {
                    // Underrun: source buffer exhausted
                    let available = max(0, existing.frameCount - offset)
                    var channels: [[Float]] = []
                    for ch in existing.channels {
                        var chSamples = available > 0 ? Array(ch[offset..<min(offset + available, ch.count)]) : []
                        chSamples.append(contentsOf: Array(repeating: Float(0), count: frames - chSamples.count))
                        channels.append(chSamples)
                    }
                    sourcesForTick[binding.sourceID] = DeterministicAudioBuffer(channels: channels)
                    for routeSpec in plan.routes where routeSpec.processObjectID == binding.processObjectID {
                        if let dBinding = plan.destinationBindings.first(where: { $0.deviceUID == routeSpec.outputDevice.uid.rawValue }) {
                            destinationUnderrunCounts[dBinding.destinationID, default: 0] += 1
                        }
                    }
                }
            } else {
                sourcesForTick[binding.sourceID] = DeterministicSignalGenerator.silence(channels: 2, frames: frames)
            }
        }

        // Include any additional source buffers set directly on runtime
        for (srcID, existing) in sourceBuffers {
            if sourcesForTick[srcID] == nil {
                let offset = Int(tickCount) * frames
                if offset + frames <= existing.frameCount {
                    sourcesForTick[srcID] = existing.subBuffer(from: offset, frameCount: frames)
                } else if allowsSourceBufferLooping {
                    let loopedOffset = offset % max(1, existing.frameCount)
                    sourcesForTick[srcID] = existing.subBuffer(from: loopedOffset, frameCount: frames)
                } else {
                    let available = max(0, existing.frameCount - offset)
                    var channels: [[Float]] = []
                    for ch in existing.channels {
                        var chSamples = available > 0 ? Array(ch[offset..<min(offset + available, ch.count)]) : []
                        chSamples.append(contentsOf: Array(repeating: Float(0), count: frames - chSamples.count))
                        channels.append(chSamples)
                    }
                    sourcesForTick[srcID] = DeterministicAudioBuffer(channels: channels)
                }
            }
        }

        // Build comprehensive node and connection topology for DAG evaluation
        var nodes = plan.nodes
        var connections = plan.connections

        if nodes.isEmpty {
            for spec in plan.routes {
                if let sourceID = plan.sourceBindings.first(where: { $0.processObjectID == spec.processObjectID })?.sourceID {
                    let sNodeID = NodeID(rawValue: sourceID.rawValue)
                    if nodes[sNodeID] == nil {
                        nodes[sNodeID] = .source(SourceNode(
                            id: sourceID,
                            displayName: "Source \(sourceID.rawValue)",
                            channelLayout: spec.sourceFormat.channelLayout
                        ))
                    }
                }
                if let destID = plan.destinationBindings.first(where: { $0.deviceUID == spec.outputDevice.uid.rawValue })?.destinationID {
                    let dNodeID = NodeID(rawValue: destID.rawValue)
                    if nodes[dNodeID] == nil {
                        nodes[dNodeID] = .destination(DestinationNode(id: destID, displayName: spec.outputDevice.name, capabilities: DestinationCapabilities(outputChannelCount: spec.outputDevice.outputChannelCount)))
                    }
                }
            }
        }

        if connections.isEmpty {
            for spec in plan.routes {
                if let sourceID = plan.sourceBindings.first(where: { $0.processObjectID == spec.processObjectID })?.sourceID,
                   let destID = plan.destinationBindings.first(where: { $0.deviceUID == spec.outputDevice.uid.rawValue })?.destinationID {
                    let conn = DAGConnection(
                        id: spec.routeID.rawValue,
                        sourceNodeID: NodeID(rawValue: sourceID.rawValue),
                        destinationNodeID: NodeID(rawValue: destID.rawValue),
                        gain: spec.configuration.gain,
                        pan: spec.configuration.pan,
                        isMuted: spec.configuration.isMuted,
                        channelMapping: spec.configuration.channelMapping
                    )
                    connections.append(conn)
                }
            }
        }

        var effectiveNodeFormats = plan.nodeFormats
        for spec in plan.routes {
            if let sourceID = plan.sourceBindings.first(where: { $0.processObjectID == spec.processObjectID })?.sourceID {
                let sNodeID = NodeID(rawValue: sourceID.rawValue)
                if effectiveNodeFormats[sNodeID] == nil {
                    effectiveNodeFormats[sNodeID] = spec.sourceFormat
                }
            }
            if let destID = plan.destinationBindings.first(where: { $0.deviceUID == spec.outputDevice.uid.rawValue })?.destinationID {
                let dNodeID = NodeID(rawValue: destID.rawValue)
                if effectiveNodeFormats[dNodeID] == nil {
                    effectiveNodeFormats[dNodeID] = spec.destinationFormat
                }
            }
        }

        // Group active route executors by destination
        var routesByDest: [DestinationID: [(spec: RouteExecutionSpec, sourceID: SourceID, executor: SimulatedRouteExecutor)]] = [:]
        for spec in plan.routes {
            guard let executor = activeExecutors[spec.routeID], await executor.state == .running else {
                continue
            }
            guard let sourceID = plan.sourceBindings.first(where: { $0.processObjectID == spec.processObjectID })?.sourceID,
                  let destID = plan.destinationBindings.first(where: { $0.deviceUID == spec.outputDevice.uid.rawValue })?.destinationID else {
                continue
            }
            routesByDest[destID, default: []].append((spec: spec, sourceID: sourceID, executor: executor))
        }

        // Determine all active destinations
        var allDestinations: Set<DestinationID> = Set(routesByDest.keys)
        for dBinding in plan.destinationBindings {
            allDestinations.insert(dBinding.destinationID)
        }
        for (nodeID, node) in nodes {
            if case .destination = node {
                allDestinations.insert(DestinationID(rawValue: nodeID.rawValue))
            }
        }

        // P2-013: plan.safetyPolicy is authoritative. isDiagnosticUnsafeMode bypasses it only for
        // measurement/diagnostic purposes (e.g. observing clipping values in tests).
        let effectivePolicy: OutputSafetyPolicy = isDiagnosticUnsafeMode ? .passthrough : safetyPolicy

        // Process each destination according to its endpoint quantum
        for destID in allDestinations {
            let destRoutes = routesByDest[destID] ?? []
            let quantum = schedulingQuantum(for: destID)
            var currentOffset = 0
            var destAccumulatedChannels: [[Float]]? = nil

            while currentOffset < frames {
                let sliceFrames = min(quantum, frames - currentOffset)
                destinationCycles[destID, default: 0] += 1

                // Slice all source inputs for this quantum window.
                // P2-012: Sources enter the DAG at their native capture format; per-edge SRC is
                // performed inside DeterministicGraphEvaluator.sumIncoming via nodeFormats.
                var sliceSourceInputs: [NodeID: DeterministicAudioBuffer] = [:]
                for (srcID, srcBuf) in sourcesForTick {
                    let nodeID = NodeID(rawValue: srcID.rawValue)
                    let sliced = srcBuf.subBuffer(from: currentOffset, frameCount: sliceFrames)
                    sliceSourceInputs[nodeID] = sliced
                }

                // Stage 1: Evaluate DAG through DeterministicGraphEvaluator
                let evalResult = try DeterministicGraphEvaluator().evaluate(
                    nodes: nodes,
                    connections: connections,
                    sourceInputs: sliceSourceInputs,
                    frameCount: sliceFrames,
                    safetyPolicy: effectivePolicy,
                    nodeFormats: effectiveNodeFormats,
                    edgeContracts: plan.edgeContracts
                )

                // Stage 2: Route-level metering per quantum slice (P2-014, P2-019: cached sub-DAG isolation)
                // For a direct Source→Destination connection the connection output buffer already
                // captures all gain/pan/channel-mapping applied by sumIncoming.
                // For intermediate topologies (Source→Bus→Proc→Dest) we evaluate only the reachable
                // sub-DAG between this source and destination with .passthrough safety to capture
                // the exact pre-limiter processed signal reaching the destination.
                for routeInfo in destRoutes {
                    let spec = routeInfo.spec
                    let sourceID = routeInfo.sourceID
                    let executor = routeInfo.executor
                    let sNodeID = NodeID(rawValue: sourceID.rawValue)
                    let dNodeID = NodeID(rawValue: destID.rawValue)

                    let routeSliceOut: DeterministicAudioBuffer? = {
                        // Fast path: direct-edge connection output exists.
                        if let connBuf = evalResult.connectionOutputs[spec.routeID.rawValue] {
                            return connBuf
                        }
                        // Check whether this source contributes via intermediate nodes to this dest.
                        guard let srcBuf = sliceSourceInputs[sNodeID] else { return nil }

                        let subDAG = self.routeSubDAGs[spec.routeID] ?? Self.computeSubDAG(
                            from: sNodeID,
                            to: dNodeID,
                            nodes: nodes,
                            connections: connections
                        )

                        guard !subDAG.nodes.isEmpty else {
                            // Fallback: direct scaled source (no intermediate path present).
                            let routeGain = (spec.configuration.isMuted || !spec.configuration.isEnabled) ? 0.0 : spec.configuration.gain
                            return srcBuf.scaled(by: routeGain)
                        }

                        // Evaluate only the isolated reachable sub-DAG for this route.
                        // Using .passthrough so we capture the exact pre-limiter value.
                        guard let isolatedResult = try? DeterministicGraphEvaluator().evaluate(
                            nodes: subDAG.nodes,
                            connections: subDAG.connections,
                            sourceInputs: [sNodeID: srcBuf],
                            frameCount: sliceFrames,
                            safetyPolicy: .passthrough,
                            nodeFormats: effectiveNodeFormats,
                            edgeContracts: plan.edgeContracts
                        ) else { return nil }
                        return isolatedResult.output(for: dNodeID)
                    }()

                    if let routeSliceOut {
                        executor.recordMetrics(
                            peak: routeSliceOut.peak(),
                            rms: routeSliceOut.rms(),
                            frames: routeSliceOut.frameCount,
                            isClipping: routeSliceOut.isClipping(),
                            clippedSamples: UInt64(routeSliceOut.clippedSampleCount())
                        )
                    }
                }

                if let destSlice = evalResult.destinationOutput(for: destID) {
                    if destAccumulatedChannels == nil {
                        destAccumulatedChannels = destSlice.channels
                    } else {
                        for c in 0..<min(destAccumulatedChannels!.count, destSlice.channelCount) {
                            destAccumulatedChannels![c].append(contentsOf: destSlice.channels[c])
                        }
                    }
                }

                currentOffset += sliceFrames
            }

            if let accChannels = destAccumulatedChannels {
                let finalBuf = DeterministicAudioBuffer(channels: accChannels)
                tickRendered[destID] = finalBuf

                // Destination-level meter
                let destReading = MeterReading(
                    peakLinear: finalBuf.peak(),
                    rmsLinear: finalBuf.rms(),
                    callbackCount: UInt64(destinationCycles[destID] ?? 0),
                    framesProcessed: UInt64(finalBuf.frameCount),
                    isClipping: finalBuf.isClipping(),
                    clippedSampleCount: UInt64(finalBuf.clippedSampleCount())
                )
                destinationMeters[destID] = destReading

                if var existingTotal = destinationOutputs[destID] {
                    for c in 0..<min(existingTotal.channelCount, finalBuf.channelCount) {
                        existingTotal.channels[c].append(contentsOf: finalBuf.channels[c])
                    }
                    destinationOutputs[destID] = existingTotal
                } else {
                    destinationOutputs[destID] = finalBuf
                }
            }
        }

        tickCount += 1
        return tickRendered
    }

    /// Advances the simulation by a continuous duration in seconds.
    @discardableResult
    public func tick(durationSeconds: Double) async throws -> [DestinationID: DeterministicAudioBuffer] {
        let totalFrames = Int(durationSeconds * sampleRate)
        let fullTicks = totalFrames / bufferSize
        let remainderFrames = totalFrames % bufferSize

        var lastRendered: [DestinationID: DeterministicAudioBuffer] = [:]
        for _ in 0..<fullTicks {
            lastRendered = try await tick(frameCount: bufferSize)
        }
        if remainderFrames > 0 {
            lastRendered = try await tick(frameCount: remainderFrames)
        }
        return lastRendered
    }

    private func startAndTrackExecutor(
        _ executor: SimulatedRouteExecutor,
        for routeID: RouteID,
        isUpdated: Bool,
        newlyStartedExecutors: inout [RouteID: SimulatedRouteExecutor],
        stagedExecutors: inout [RouteID: SimulatedRouteExecutor],
        failedStartupCleanupExecutors: inout [RouteID: SimulatedRouteExecutor],
        startupCompensationErrors: inout [RouteID: String]
    ) async throws {
        let shouldFailStart: Bool = {
            switch failureMode {
            case .failRouteStart(let id): return routeID == id
            case .failRouteStartAndStop(let id, _): return routeID == id
            default: return false
            }
        }()
        if shouldFailStart {
            let err = isUpdated ? "Injected route start failure for updated route \(routeID)" : "Injected route start failure for added route \(routeID)"
            startupErrors[routeID] = err

            switch failureMode {
            case .failRouteStop(let failingRouteID),
                 .failRouteStartAndStop(_, let failingRouteID):
                if routeID == failingRouteID {
                    executor.shouldFailStop = true
                }
            default:
                break
            }

            do {
                try await executor.stop()
            } catch let stopError {
                failedStartupCleanupExecutors[routeID] = executor
                let msg = "\(err); cleanup stop also failed: \(stopError.localizedDescription)"
                startupCompensationErrors[routeID] = msg
                throw AudioRouterError.executionFailed(msg)
            }
            throw AudioRouterError.executionFailed(err)
        }

        do {
            try await executor.start()
            newlyStartedExecutors[routeID] = executor
            stagedExecutors[routeID] = executor
        } catch {
            startupErrors[routeID] = error.localizedDescription
            switch failureMode {
            case .failRouteStop(let failingRouteID),
                 .failRouteStartAndStop(_, let failingRouteID):
                if routeID == failingRouteID {
                    executor.shouldFailStop = true
                }
            default:
                break
            }
            do {
                try await executor.stop()
            } catch let stopError {
                failedStartupCleanupExecutors[routeID] = executor
                let msg = "Start failed: \(error.localizedDescription); cleanup stop also failed: \(stopError.localizedDescription)"
                startupCompensationErrors[routeID] = msg
                throw AudioRouterError.executionFailed(msg)
            }
            throw error
        }
    }

    /// Computes the minimal reachable sub-DAG between a source node and a destination node (P2-019).
    public static func computeSubDAG(
        from sNodeID: NodeID,
        to dNodeID: NodeID,
        nodes: [NodeID: GraphNode],
        connections: [DAGConnection]
    ) -> (nodes: [NodeID: GraphNode], connections: [DAGConnection]) {
        // 1. Forward reachability from sNodeID
        var forwardReachable: Set<NodeID> = [sNodeID]
        var changed = true
        while changed {
            changed = false
            for conn in connections {
                if forwardReachable.contains(conn.sourceNodeID) && !forwardReachable.contains(conn.destinationNodeID) {
                    forwardReachable.insert(conn.destinationNodeID)
                    changed = true
                }
            }
        }
        guard forwardReachable.contains(dNodeID) else {
            return (nodes: [:], connections: [])
        }

        // 2. Backward reachability from dNodeID
        var backwardReachable: Set<NodeID> = [dNodeID]
        changed = true
        while changed {
            changed = false
            for conn in connections {
                if backwardReachable.contains(conn.destinationNodeID) && !backwardReachable.contains(conn.sourceNodeID) {
                    backwardReachable.insert(conn.sourceNodeID)
                    changed = true
                }
            }
        }

        let subNodesSet = forwardReachable.intersection(backwardReachable)
        var subNodes: [NodeID: GraphNode] = [:]
        for id in subNodesSet {
            if let node = nodes[id] {
                subNodes[id] = node
            }
        }
        let subConns = connections.filter { subNodesSet.contains($0.sourceNodeID) && subNodesSet.contains($0.destinationNodeID) }
        return (nodes: subNodes, connections: subConns)
    }
}
