import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
import OSLog
import AudioRouterDiagnostics

/// Actor owning all active route executors.
/// Applies execution plans atomically and isolates partial failures.
public actor AudioRuntime: AudioRuntimeControlling {
    private var activeExecutors: [RouteID: any RouteExecuting] = [:]
    private var startupErrors: [RouteID: String] = [:]
    public private(set) var currentPlan: ExecutionPlan?
    public private(set) var isDegraded: Bool = false
    private let tapManager: ProcessTapManager
    private let aggregateManager: AggregateDeviceManager
    private let eventBus: EventBus

    public let coordinator: SharedNativeExecutionCoordinator

    /// Injectable executor factory for testing and simulation.
    public var executorFactory: ((RouteExecutionSpec) -> (any RouteExecuting))?

    public init(
        tapManager: ProcessTapManager,
        aggregateManager: AggregateDeviceManager,
        eventBus: EventBus,
        ioProcStarter: (@Sendable (_ aggregateObjectID: AudioObjectID) throws -> AudioDeviceIOProcID)? = nil,
        ioProcStopper: (@Sendable (_ aggregateObjectID: AudioObjectID, _ procID: AudioDeviceIOProcID) -> Void)? = nil
    ) {
        self.tapManager = tapManager
        self.aggregateManager = aggregateManager
        self.eventBus = eventBus
        self.coordinator = SharedNativeExecutionCoordinator(
            tapManager: tapManager,
            aggregateManager: aggregateManager,
            eventBus: eventBus,
            ioProcStarter: ioProcStarter,
            ioProcStopper: ioProcStopper
        )
    }

    /// Applies an execution plan transactionally.
    ///
    /// **Phase 3 path**: If `plan.routeBindings` is non-empty (all plans produced by `GraphCompiler`),
    /// the call is delegated entirely to `coordinator.apply(plan:)`. The coordinator manages shared
    /// taps, aggregates, and destination sessions with per-destination tap isolation and full rollback.
    ///
    /// **Legacy path**: If `plan.routeBindings` is empty (plans constructed directly in tests or
    /// old-style callers), the existing per-route executor diff loop is used unchanged.
    public func apply(_ plan: ExecutionPlan) async throws {
        // Phase 3 path — all GraphCompiler-generated plans have routeBindings populated.
        if !plan.routeBindings.isEmpty {
            try await coordinator.apply(plan: plan)
            currentPlan = plan
            isDegraded = false
            activeExecutors = [:]
            return
        }

        // Legacy path — kept for backward compatibility with executor-only tests.
        let diff = ExecutionPlanDiff.compute(from: currentPlan, to: plan)

        let previousPlan = self.currentPlan
        let previousExecutors = self.activeExecutors
        let previousErrors = self.startupErrors

        var stagedExecutors = self.activeExecutors
        var newlyStartedExecutors: [RouteID: any RouteExecuting] = [:]
        var stoppedOldExecutors: [RouteID: any RouteExecuting] = [:]
        var inPlaceUpdatedRoutes: [RouteID: RouteConfiguration] = [:]
        var failedStartupCleanupExecutors: [RouteID: any RouteExecuting] = [:]
        var startupCompensationErrors: [RouteID: String] = [:]

        do {
            // 1. Updated routes requiring restart
            for spec in diff.updated {
                guard let oldSpec = currentPlan?.routes.first(where: { $0.routeID == spec.routeID }) else {
                    continue
                }

                if requiresRestart(from: oldSpec, to: spec) {
                    if let oldExecutor = stagedExecutors.removeValue(forKey: spec.routeID) {
                        // P1-E: throw on stop failure so the transaction aborts before the
                        // replacement executor starts — prevents duplicate active executors.
                        try await oldExecutor.stop()
                        stoppedOldExecutors[spec.routeID] = oldExecutor
                        await eventBus.publish(RouteStateChanged(
                            routeID: spec.routeID,
                            previousState: .running,
                            newState: .stopped
                        ))
                    }

                    let newExecutor = createExecutor(for: spec)
                    try await startAndTrackExecutor(
                        newExecutor,
                        for: spec.routeID,
                        initialState: .stopped,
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
                let newExecutor = createExecutor(for: spec)
                try await startAndTrackExecutor(
                    newExecutor,
                    for: spec.routeID,
                    initialState: .idle,
                    newlyStartedExecutors: &newlyStartedExecutors,
                    stagedExecutors: &stagedExecutors,
                    failedStartupCleanupExecutors: &failedStartupCleanupExecutors,
                    startupCompensationErrors: &startupCompensationErrors
                )
            }

            // 3. Removed routes (safely stop after all added/updated succeed)
            for spec in diff.removed {
                startupErrors.removeValue(forKey: spec.routeID)
                if let oldExecutor = stagedExecutors[spec.routeID] {
                    do {
                        try await oldExecutor.stop()
                    } catch {
                        os.Logger.audio.error("Failed to stop removed route \(spec.routeID): \(error)")
                        self.startupErrors[spec.routeID] = "Stop failed: \(error.localizedDescription)"
                        throw error
                    }
                    stagedExecutors.removeValue(forKey: spec.routeID)
                    stoppedOldExecutors[spec.routeID] = oldExecutor
                    await eventBus.publish(RouteStateChanged(
                        routeID: spec.routeID,
                        previousState: .running,
                        newState: .stopped
                    ))
                }
            }

            // 4. Commit transaction
            self.activeExecutors = stagedExecutors
            self.currentPlan = plan
            for routeID in stagedExecutors.keys {
                self.startupErrors.removeValue(forKey: routeID)
            }
            if self.startupErrors.isEmpty {
                self.isDegraded = false
            }
        } catch {
            os.Logger.audio.error("AudioRuntime.apply transaction failed; rolling back: \(error)")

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
                do {
                    try await newExecutor.stop()
                    await eventBus.publish(RouteStateChanged(
                        routeID: routeID,
                        previousState: .running,
                        newState: .stopped
                    ))
                } catch {
                    compensationFailed = true
                    self.isDegraded = true
                    rollbackErrors[routeID] = "Rollback failed to stop newly started executor: \(error.localizedDescription)"
                    restoredExecutors[routeID] = newExecutor
                    os.Logger.audio.error("Rollback stop failure for route \(routeID): \(error)")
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
                        os.Logger.audio.error("Rollback config revert failure for route \(routeID): \(error)")
                    }
                }
            }

            // Restart stopped old executors
            for (routeID, oldExecutor) in stoppedOldExecutors {
                do {
                    try await oldExecutor.start()
                    await eventBus.publish(RouteStateChanged(
                        routeID: routeID,
                        previousState: .stopped,
                        newState: .running
                    ))
                } catch {
                    compensationFailed = true
                    os.Logger.audio.error("Failed to restart previous executor for route \(routeID) during rollback: \(error)")
                    restoredExecutors.removeValue(forKey: routeID)
                    rollbackErrors[routeID] = "Rollback restart failed: \(error.localizedDescription)"
                    self.isDegraded = true
                    await eventBus.publish(RouteStateChanged(
                        routeID: routeID,
                        previousState: .stopped,
                        newState: .error
                    ))
                }
            }

            // Restore state snapshot
            self.activeExecutors = restoredExecutors
            self.startupErrors = rollbackErrors

            if compensationFailed {
                self.isDegraded = true
                self.currentPlan = nil
                let combinedMessage = "Transaction failed (\(error.localizedDescription)); rollback compensation also failed: \(rollbackErrors.values.joined(separator: "; "))"
                os.Logger.audio.error("\(combinedMessage)")
                throw AudioRouterError.executionFailed(combinedMessage)
            } else {
                self.currentPlan = previousPlan
                throw error
            }
        }
    }

    /// Stops all running routes and cleans up resources.
    public func stopAll() async {
        await coordinator.stopAll()
        var unstoppedExecutors: [RouteID: any RouteExecuting] = [:]
        for (routeID, executor) in activeExecutors {
            let st = await executor.state
            if st == .stopped {
                continue
            }
            do {
                try await executor.stop()
                await eventBus.publish(RouteStateChanged(
                    routeID: routeID,
                    previousState: .running,
                    newState: .stopped
                ))
                startupErrors.removeValue(forKey: routeID)
            } catch {
                os.Logger.audio.error("Failed to stop route \(routeID) during stopAll: \(error)")
                startupErrors[routeID] = "Stop failed: \(error.localizedDescription)"
                unstoppedExecutors[routeID] = executor
                isDegraded = true
                await eventBus.publish(RouteStateChanged(
                    routeID: routeID,
                    previousState: .running,
                    newState: .error
                ))
            }
        }
        activeExecutors = unstoppedExecutors
        if unstoppedExecutors.isEmpty {
            isDegraded = false
            currentPlan = nil
        }
    }

    /// Retrieves an active executor for a route.
    public func executor(for routeID: RouteID) -> (any RouteExecuting)? {
        activeExecutors[routeID]
    }

    /// Retrieves the last startup error for a route if it failed to start.
    public func startupError(for routeID: RouteID) -> String? {
        startupErrors[routeID]
    }

    /// Number of currently active executors (legacy path + Phase 3 coordinator routes).
    public var activeExecutorCount: Int {
        activeExecutors.count
    }

    /// Total active route count across both the legacy executor path and the Phase 3 coordinator.
    /// Use this to determine whether any routes are currently running.
    public var totalActiveRouteCount: Int {
        get async {
            activeExecutors.count + (await coordinator.activeRouteCount)
        }
    }

    /// Retrieves the explicit typed runtime status for a route.
    /// For Phase 3 routes (managed by the shared coordinator), coordinator state is authoritative.
    public func routeStatus(for routeID: RouteID) async -> RouteRuntimeStatus? {
        // Phase 3 path: check coordinator first.
        let coordinatorState = await coordinator.state(for: routeID)
        let coordinatorRouteCount = await coordinator.activeRouteCount
        if coordinatorState != .idle || coordinatorRouteCount > 0 {
            switch coordinatorState {
            case .running:
                return .running(backend: .coreAudioProcessTap)
            case .degraded:
                return .degraded(backend: .coreAudioProcessTap, reason: await coordinator.failureReason(for: routeID) ?? "Degraded")
            case .recovering:
                return .recovering(backend: .coreAudioProcessTap)
            case .preparing, .starting:
                return .starting(backend: .coreAudioProcessTap)
            case .stopping, .stopped:
                return .stopped
            case .failed, .error:
                let err = await coordinator.failureReason(for: routeID) ?? "Coordinator reported failure"
                return .failed(error: err, failureCode: .backendUnavailable)
            case .idle:
                break  // fall through to legacy path
            default:
                break
            }
        }

        // Legacy executor path.
        if let executor = activeExecutors[routeID] {
            let actualState = await executor.state
            switch actualState {
            case .running:
                return .running(backend: .coreAudioProcessTap)
            case .degraded:
                return .degraded(backend: .coreAudioProcessTap, reason: "Route running in degraded mode")
            case .recovering:
                return .recovering(backend: .coreAudioProcessTap)
            case .starting, .preparing:
                return .starting(backend: .coreAudioProcessTap)
            case .stopping, .stopped, .idle:
                return .stopped
            case .permissionDenied:
                return .failed(error: "System permission denied", failureCode: .permissionDenied)
            case .error, .unavailable, .failed:
                let err = startupErrors[routeID] ?? "Executor reported error state"
                return .failed(error: err, failureCode: .backendUnavailable)
            }
        }
        if let startupErr = startupErrors[routeID] {
            return .failed(error: startupErr, failureCode: .backendUnavailable)
        }
        return nil
    }

    private func requiresRestart(from old: RouteExecutionSpec, to new: RouteExecutionSpec) -> Bool {
        old.processObjectID != new.processObjectID ||
        old.outputDevice != new.outputDevice ||
        old.configuration.muteSource != new.configuration.muteSource
    }

    private func createExecutor(for spec: RouteExecutionSpec) -> any RouteExecuting {
        if let factory = executorFactory {
            return factory(spec)
        }
        return NativeRouteExecutor(
            routeID: spec.routeID,
            processObjectID: spec.processObjectID,
            outputDevice: spec.outputDevice,
            sourceFormat: spec.sourceFormat,
            configuration: spec.configuration,
            tapManager: tapManager,
            aggregateManager: aggregateManager
        )
    }

    private func startAndTrackExecutor(
        _ executor: any RouteExecuting,
        for routeID: RouteID,
        initialState: RouteActualState,
        newlyStartedExecutors: inout [RouteID: any RouteExecuting],
        stagedExecutors: inout [RouteID: any RouteExecuting],
        failedStartupCleanupExecutors: inout [RouteID: any RouteExecuting],
        startupCompensationErrors: inout [RouteID: String]
    ) async throws {
        await eventBus.publish(RouteStateChanged(
            routeID: routeID,
            previousState: initialState,
            newState: .starting
        ))
        do {
            try await executor.start()
            newlyStartedExecutors[routeID] = executor
            stagedExecutors[routeID] = executor
            await eventBus.publish(RouteStateChanged(
                routeID: routeID,
                previousState: .starting,
                newState: .running
            ))
        } catch {
            await eventBus.publish(RouteStateChanged(
                routeID: routeID,
                previousState: .starting,
                newState: .error
            ))
            os.Logger.audio.error("Failed to start route \(routeID): \(error)")
            self.startupErrors[routeID] = error.localizedDescription

            do {
                try await executor.stop()
            } catch let stopError {
                failedStartupCleanupExecutors[routeID] = executor
                let msg = "Start failed (\(error.localizedDescription)); cleanup stop also failed: \(stopError.localizedDescription)"
                startupCompensationErrors[routeID] = msg
                os.Logger.audio.fault("\(msg)")
                throw AudioRouterError.executionFailed(msg)
            }
            throw error
        }
    }
}
