import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
import AudioRouterDiagnostics
import OSLog

/// Structure tracking an active shared source capture session (Phase 3).
public struct SourceCaptureSession: Sendable {
    public let processObjectID: PlatformObjectHandle
    public let tapHandle: TapHandle
    public var attachedRouteIDs: Set<RouteID>
    public var muteSourceRouteIDs: Set<RouteID>

    public init(
        processObjectID: PlatformObjectHandle,
        tapHandle: TapHandle,
        attachedRouteIDs: Set<RouteID> = [],
        muteSourceRouteIDs: Set<RouteID> = []
    ) {
        self.processObjectID = processObjectID
        self.tapHandle = tapHandle
        self.attachedRouteIDs = attachedRouteIDs
        self.muteSourceRouteIDs = muteSourceRouteIDs
    }
}

/// Actor orchestrating shared native execution resources across routes (Phase 3).
///
/// Responsibilities:
/// - Maintains shared source capture sessions: 1 tap per unique process ID, reference counted.
/// - Maintains shared destination output sessions: 1 aggregate device & IOProc per unique output device,
///   performing hardware-synchronized multi-source summation and anti-clipping limiting.
/// - Each destination session receives only the source taps referenced by its own route bindings,
///   in a deterministic, sorted order used consistently for aggregate creation and slot offsets.
/// - apply(plan:) is transactional: partial failures roll back all newly attached resources
///   without disturbing routes that were already running before the transaction.
/// - Isolates route-level runtime failures so an error on one route does not affect sibling or unrelated routes.
/// - Guarantees leak-free lifecycle teardown.
public actor SharedNativeExecutionCoordinator {
    private let tapManager: ProcessTapManager
    private let aggregateManager: AggregateDeviceManager
    private let eventBus: EventBus

    private var sourceSessions: [PlatformObjectHandle: SourceCaptureSession] = [:]
    private var destinationSessions: [DeviceUID: DestinationOutputSession] = [:]
    private var activeBindings: [RouteID: RouteBinding] = [:]
    private var routeExecutors: [RouteID: NativeRouteExecutor] = [:]
    private var routeStates: [RouteID: RouteActualState] = [:]
    private var routeFailureReasons: [RouteID: String] = [:]

    /// Optional configuration hook invoked when a new DestinationOutputSession is instantiated.
    public var destinationSessionConfigurator: ((DestinationOutputSession) -> Void)?

    public func setDestinationSessionConfigurator(
        _ configurator: ((DestinationOutputSession) -> Void)?
    ) {
        self.destinationSessionConfigurator = configurator
    }

    private let ioProcStarter: (@Sendable (_ aggregateObjectID: AudioObjectID) throws -> AudioDeviceIOProcID)?
    private let ioProcStopper: (@Sendable (_ aggregateObjectID: AudioObjectID, _ procID: AudioDeviceIOProcID) -> Void)?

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
        self.ioProcStarter = ioProcStarter
        self.ioProcStopper = ioProcStopper
    }

    /// Number of active source capture sessions currently maintained.
    public var activeSourceSessionCount: Int {
        sourceSessions.count
    }

    /// Number of active destination output sessions currently maintained.
    public var activeDestinationSessionCount: Int {
        destinationSessions.count
    }

    /// Number of active route bindings currently running.
    public var activeRouteCount: Int {
        activeBindings.count
    }

    /// Current lifecycle state of a route.
    public func state(for routeID: RouteID) -> RouteActualState {
        routeStates[routeID] ?? .idle
    }

    /// Route executor instance for external inspection or parameter updates.
    public func executor(for routeID: RouteID) -> NativeRouteExecutor? {
        routeExecutors[routeID]
    }

    /// Failure reason if a route encountered an execution error.
    public func failureReason(for routeID: RouteID) -> String? {
        routeFailureReasons[routeID]
    }

    /// Returns the sorted, deduplicated tap UIDs belonging only to source sessions that feed
    /// routes targeting the given destination device. This guarantees:
    ///   - No cross-destination tap contamination.
    ///   - Deterministic ordering used consistently for aggregate creation and slot channel offsets.
    private func sourceTapUIDs(for destinationGroupID: DeviceUID) -> [String] {
        var seen = Set<PlatformObjectHandle>()
        var tapUIDs: [String] = []
        for binding in activeBindings.values where binding.destinationGroupID == destinationGroupID {
            guard seen.insert(binding.sourceGroupID).inserted else { continue }
            if let uid = sourceSessions[binding.sourceGroupID]?.tapHandle.tapUID {
                tapUIDs.append(uid)
            }
        }
        return tapUIDs.sorted()
    }

    // MARK: - Transactional Apply

    /// Synchronizes native execution sessions against a compiled execution plan transactionally.
    ///
    /// The entire set of added routes is treated as a single atomic unit:
    /// if any route attachment fails, all routes attached during this call are detached and
    /// any newly created sessions are torn down before the error is rethrown. Routes that were
    /// already active before this call are never disturbed by a mid-transaction failure.
    public func apply(
        plan: ExecutionPlan,
        executorFactory: ((RouteExecutionSpec) -> NativeRouteExecutor)? = nil
    ) async throws {
        let targetBindings = plan.routeBindings
        let targetMap = Dictionary(uniqueKeysWithValues: targetBindings.map { ($0.routeID, $0) })

        // 1. Identify added, removed, and updated routes
        var added: [RouteBinding] = []
        var removed: [RouteBinding] = []
        var updated: [RouteBinding] = []

        for binding in targetBindings {
            if let existing = activeBindings[binding.routeID] {
                if existing != binding {
                    updated.append(binding)
                }
            } else {
                added.append(binding)
            }
        }

        for (routeID, existing) in activeBindings where targetMap[routeID] == nil {
            removed.append(existing)
        }

        // 2. Snapshot state before the transaction begins (for rollback).
        let snapshotSourceSessions = sourceSessions
        let snapshotDestinationSessions = destinationSessions
        let snapshotActiveBindings = activeBindings
        let snapshotRouteStates = routeStates
        let snapshotRouteFailureReasons = routeFailureReasons
        let snapshotRouteExecutors = routeExecutors

        // Track what this transaction creates so rollback is precise.
        var transactionAttachedRouteIDs: [RouteID] = []
        var transactionNewSourceProcessIDs: Set<PlatformObjectHandle> = []
        var transactionNewDestinationUIDs: Set<DeviceUID> = []

        do {
            // 3. Attach newly added routes
            for binding in added {
                let isNewSource = snapshotSourceSessions[binding.sourceGroupID] == nil
                let isNewDestination = snapshotDestinationSessions[binding.destinationGroupID] == nil

                try await attachRoute(binding: binding, plan: plan, executorFactory: executorFactory)

                transactionAttachedRouteIDs.append(binding.routeID)
                if isNewSource { transactionNewSourceProcessIDs.insert(binding.sourceGroupID) }
                if isNewDestination { transactionNewDestinationUIDs.insert(binding.destinationGroupID) }
            }

            // 4. Update existing routes in-place (no rollback needed — in-place param updates are safe)
            for binding in updated {
                try await updateRoute(binding: binding)
            }

            // 5. Detach removed routes cleanly
            for binding in removed {
                await detachRoute(binding: binding)
            }

        } catch {
            // ROLLBACK: detach all routes attached during this transaction (in reverse order).
            for routeID in transactionAttachedRouteIDs.reversed() {
                if let binding = activeBindings[routeID] {
                    await detachRoute(binding: binding)
                }
            }

            // Stop and remove destination sessions created during this transaction.
            for devUID in transactionNewDestinationUIDs {
                if let session = destinationSessions[devUID] {
                    await session.stop()
                    destinationSessions.removeValue(forKey: devUID)
                }
            }

            // Force-destroy source taps created during this transaction.
            for procID in transactionNewSourceProcessIDs {
                if let srcSession = sourceSessions[procID] {
                    try? await tapManager.forceDestroyTap(srcSession.tapHandle)
                    sourceSessions.removeValue(forKey: procID)
                }
            }

            // Restore full pre-transaction snapshot so coordinator state is exactly as before.
            sourceSessions = snapshotSourceSessions
            destinationSessions = snapshotDestinationSessions
            activeBindings = snapshotActiveBindings
            routeStates = snapshotRouteStates
            routeFailureReasons = snapshotRouteFailureReasons
            routeExecutors = snapshotRouteExecutors

            throw error
        }
    }

    // MARK: - Route Attachment

    /// Attaches and activates a single route binding within the shared sessions.
    private func attachRoute(
        binding: RouteBinding,
        plan: ExecutionPlan,
        executorFactory: ((RouteExecutionSpec) -> NativeRouteExecutor)? = nil
    ) async throws {
        let routeID = binding.routeID
        await transitionRoute(routeID, to: .preparing)

        do {
            // A. Shared Source Session — reuse if already allocated for this process.
            let procID = binding.sourceGroupID
            let tapHandle: TapHandle
            if var srcSession = sourceSessions[procID] {
                // Reuse existing tap; ProcessTapManager handles ref count and dynamic mute update.
                tapHandle = try await tapManager.createTap(
                    processObjectID: procID,
                    name: "AudioRouter.\(procID.rawValue)",
                    muteSource: binding.configuration.muteSource
                )
                srcSession.attachedRouteIDs.insert(routeID)
                if binding.configuration.muteSource {
                    srcSession.muteSourceRouteIDs.insert(routeID)
                }
                sourceSessions[procID] = srcSession
            } else {
                tapHandle = try await tapManager.createTap(
                    processObjectID: procID,
                    name: "AudioRouter.\(procID.rawValue)",
                    muteSource: binding.configuration.muteSource
                )
                let newSession = SourceCaptureSession(
                    processObjectID: procID,
                    tapHandle: tapHandle,
                    attachedRouteIDs: [routeID],
                    muteSourceRouteIDs: binding.configuration.muteSource ? [routeID] : []
                )
                sourceSessions[procID] = newSession
            }

            // B. Shared Destination Session — reuse if already started for this device.
            let devUID = binding.destinationGroupID
            let destSession: DestinationOutputSession
            if let existing = destinationSessions[devUID] {
                destSession = existing
            } else {
                guard let destExec = plan.sharedDestinations.first(where: { $0.deviceUID == devUID }) else {
                    throw AudioRouterError.engineStartFailed("Missing SharedDestinationExecution for \(devUID.rawValue)")
                }
                destSession = DestinationOutputSession(
                    deviceUID: devUID,
                    outputDevice: destExec.outputDevice,
                    outputFormat: destExec.outputFormat,
                    aggregateManager: aggregateManager,
                    ioProcStarter: ioProcStarter,
                    ioProcStopper: ioProcStopper
                )
                destinationSessionConfigurator?(destSession)
                destinationSessions[devUID] = destSession
            }

            // C. Create or retrieve route executor handle (lightweight parameter/meter holder only).
            //    NativeRouteExecutor MUST NOT call .start() in the shared path — it owns no tap or aggregate.
            let executor: NativeRouteExecutor
            if let existingExec = routeExecutors[routeID] {
                executor = existingExec
            } else if let factory = executorFactory, let spec = plan.routes.first(where: { $0.routeID == routeID }) {
                executor = factory(spec)
            } else if let spec = plan.routes.first(where: { $0.routeID == routeID }) {
                executor = NativeRouteExecutor(
                    routeID: spec.routeID,
                    processObjectID: spec.processObjectID,
                    outputDevice: spec.outputDevice,
                    sourceFormat: spec.sourceFormat,
                    configuration: spec.configuration,
                    tapManager: tapManager,
                    aggregateManager: aggregateManager
                )
            } else {
                throw AudioRouterError.engineStartFailed("Cannot build route executor for \(routeID)")
            }

            // Attach route slot to destination session.
            await destSession.attachRoute(
                binding,
                tapUID: tapHandle.tapUID,
                parameters: executor.atomicParameters,
                meter: executor.atomicMeter
            )

            // D. Register the binding before calling sourceTapUIDs so the new route is visible.
            activeBindings[routeID] = binding

            // Start (or restart) destination aggregate with only taps relevant to this destination.
            let tapUIDs = sourceTapUIDs(for: devUID)
            try await destSession.start(tapUIDs: tapUIDs)

            routeExecutors[routeID] = executor
            routeFailureReasons.removeValue(forKey: routeID)
            executor.markRunning()
            await transitionRoute(routeID, to: .running)
        } catch {
            await isolateRouteFailure(routeID, error: error)
            throw error
        }
    }

    // MARK: - Route Update & Detach

    /// Updates a route's parameters in-place without stream disruption.
    private func updateRoute(binding: RouteBinding) async throws {
        let routeID = binding.routeID
        activeBindings[routeID] = binding

        if let executor = routeExecutors[routeID] {
            try executor.updateConfiguration(binding.configuration)
        }
        if let destSession = destinationSessions[binding.destinationGroupID],
           let executor = routeExecutors[routeID],
           let srcSession = sourceSessions[binding.sourceGroupID] {
            await destSession.attachRoute(
                binding,
                tapUID: srcSession.tapHandle.tapUID,
                parameters: executor.atomicParameters,
                meter: executor.atomicMeter
            )
        }
    }

    /// Detaches a route and reclaims shared resources when reference counts reach zero.
    private func detachRoute(binding: RouteBinding) async {
        let routeID = binding.routeID
        await transitionRoute(routeID, to: .stopping)

        // 1. Detach from destination session
        if let destSession = destinationSessions[binding.destinationGroupID] {
            await destSession.detachRoute(routeID)
            if await destSession.routeCount == 0 {
                await destSession.stop()
                destinationSessions.removeValue(forKey: binding.destinationGroupID)
            }
        }
        activeBindings.removeValue(forKey: routeID)

        // 2. Detach from source session
        let procID = binding.sourceGroupID
        if var srcSession = sourceSessions[procID] {
            srcSession.attachedRouteIDs.remove(routeID)
            srcSession.muteSourceRouteIDs.remove(routeID)
            if srcSession.attachedRouteIDs.isEmpty {
                do {
                    try await tapManager.destroyTap(srcSession.tapHandle)
                } catch {
                    os.Logger.audio.error("Failed to destroy tap on detach: \(error)")
                }
                sourceSessions.removeValue(forKey: procID)
            } else {
                sourceSessions[procID] = srcSession
                try? await tapManager.releaseTap(for: procID, muteSource: binding.configuration.muteSource)
            }
        }

        if let exec = routeExecutors.removeValue(forKey: routeID) {
            exec.markStopped()
        }
        await transitionRoute(routeID, to: .stopped)
    }

    // MARK: - Runtime Failure Isolation

    /// Isolates a post-attachment runtime failure to an individual route without tearing down
    /// healthy shared sessions. For attach-time errors, rollback is handled in apply(plan:).
    public func isolateRouteFailure(_ routeID: RouteID, error: Error) async {
        routeFailureReasons[routeID] = error.localizedDescription
        if let executor = routeExecutors[routeID] {
            executor.markFailed()
        }
        await transitionRoute(routeID, to: .failed)
        os.Logger.audio.error("Isolated failure on route \(routeID): \(error)")
    }

    // MARK: - Lifecycle Helpers

    /// Safely transitions route lifecycle state and publishes the event.
    private func transitionRoute(_ routeID: RouteID, to newState: RouteActualState) async {
        let previous = routeStates[routeID] ?? .idle
        routeStates[routeID] = newState
        await eventBus.publish(RouteStateChanged(
            routeID: routeID,
            previousState: previous,
            newState: newState
        ))
    }

    /// Stops all running native execution sessions cleanly.
    public func stopAll() async {
        for (_, session) in destinationSessions {
            await session.stop()
        }
        destinationSessions.removeAll()

        for (_, srcSession) in sourceSessions {
            try? await tapManager.forceDestroyTap(srcSession.tapHandle)
        }
        sourceSessions.removeAll()

        for (routeID, exec) in routeExecutors {
            exec.markStopped()
            await transitionRoute(routeID, to: .stopped)
        }
        routeExecutors.removeAll()
        activeBindings.removeAll()
        routeStates.removeAll()
        routeFailureReasons.removeAll()
    }
}
