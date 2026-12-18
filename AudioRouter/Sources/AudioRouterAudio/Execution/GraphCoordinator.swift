import Foundation
import os
import AudioRouterCore
import AudioRouterPlatform
import AudioRouterDiagnostics

/// Coordinates the end-to-end pipeline:
/// Canonical RoutingGraph → compile → diff → apply atomically via AudioRuntime.
///
/// If compilation or partial execution encounters issues, existing stable routes
/// remain undisturbed.
public actor GraphCoordinator {
    private let compiler: GraphCompiler
    private let runtime: any AudioRuntimeControlling
    private let deviceProvider: any DeviceProviding
    private let processProvider: any ProcessProviding
    private let eventBus: EventBus
    private var currentRoutingGraph: RoutingGraph
    private var autoRecoveryTask: Task<Void, Never>?

    public private(set) var isRecoveryDegraded: Bool = false
    public private(set) var recoveryAttemptCount: Int = 0
    public private(set) var lastRecoveryError: (any Error)? = nil
    public private(set) var lastFailedRecoveryRevision: StateRevision? = nil

    public init(
        compiler: GraphCompiler = GraphCompiler(),
        runtime: any AudioRuntimeControlling,
        deviceProvider: any DeviceProviding,
        processProvider: any ProcessProviding,
        eventBus: EventBus
    ) {
        self.compiler = compiler
        self.runtime = runtime
        self.deviceProvider = deviceProvider
        self.processProvider = processProvider
        self.eventBus = eventBus
        self.currentRoutingGraph = RoutingGraph(revision: StateRevision(rawValue: 0))
        self.autoRecoveryTask = nil
    }

    /// Applies a canonical RoutingGraph directly and transactionally:
    /// validate → compile → prepare → apply → commit.
    /// If compilation or runtime application fails, the update is rejected,
    /// the previous state remains active and installed, and the error is thrown.
    public func applyGraph(
        _ graph: RoutingGraph,
        enableAutoRecovery: Bool = true
    ) async throws {
        guard graph.revision > self.currentRoutingGraph.revision else {
            throw AudioRouterError.staleRevision(
                applied: graph.revision,
                current: self.currentRoutingGraph.revision
            )
        }

        // 1. Transactional compilation & validation directly from graph
        let plan = try await compiler.compile(
            graph: graph,
            deviceProvider: deviceProvider,
            processProvider: processProvider
        )

        // 2. Apply execution plan atomically to runtime
        try await runtime.apply(plan)

        // 3. Update route metadata (actualState, backend, revisions) based on typed runtime status
        let plannedRouteIDs = Set(plan.routes.map(\.routeID))
        let updatedRoutes = await updateRouteStates(
            graph: graph,
            plannedRouteIDs: plannedRouteIDs
        )

        // 4. Commit new state only after successful compilation & application
        self.currentRoutingGraph = RoutingGraph(
            revision: graph.revision,
            executionRevision: graph.executionRevision,
            sourceEntities: graph.sourceEntities,
            destinationEntities: graph.destinationEntities,
            routeEntities: updatedRoutes,
            nodeCatalog: graph.nodeCatalog,
            routingPolicy: graph.routingPolicy
        )

        // 5. Publish revision update
        await eventBus.publish(GraphRevisionPublished(revision: graph.revision))

        if enableAutoRecovery && autoRecoveryTask == nil {
            await startAutoRecovery()
        }
    }

    /// Explicitly restores or imports an external graph configuration with separate restore semantics,
    /// advancing the logical revision beyond the current revision to guarantee monotonicity.
    public func restoreGraph(
        _ graph: RoutingGraph,
        enableAutoRecovery: Bool = true
    ) async throws {
        let restoredRevision = max(self.currentRoutingGraph.revision.next(), graph.revision)
        let restoredGraph = RoutingGraph(
            revision: restoredRevision,
            executionRevision: self.currentRoutingGraph.executionRevision,
            sourceEntities: graph.sourceEntities,
            destinationEntities: graph.destinationEntities,
            routeEntities: graph.routeEntities,
            nodeCatalog: graph.nodeCatalog,
            routingPolicy: graph.routingPolicy
        )
        try await applyGraph(restoredGraph, enableAutoRecovery: enableAutoRecovery)
    }

    /// Internal test helper: applies a collection of domain routes transactionally by compiling and committing to the active runtime.
    internal func applyGraph(
        routes: [Route],
        revision: StateRevision? = nil,
        enableAutoRecovery: Bool = true
    ) async throws {
        let rev = revision ?? currentRoutingGraph.revision.next()
        var sources: [SourceID: Source] = [:]
        var destinations: [DestinationID: Destination] = [:]
        var routesMap: [RouteID: Route] = [:]
        var nodeCatalog: [NodeID: GraphNode] = [:]

        for r in routes {
            routesMap[r.id] = r
            let src = r.source
            let s = Source(
                id: r.sourceID,
                displayName: src.displayName,
                kind: .application,
                identity: SourceIdentity(bundleIdentifier: src.bundleID.rawValue),
                availability: .available
            )
            sources[r.sourceID] = s
            nodeCatalog[NodeID(rawValue: r.sourceID.rawValue)] = .source(
                SourceNode(id: r.sourceID, displayName: src.displayName, capabilities: SourceCapabilities())
            )

            let dst = r.destination
            let d = Destination(
                id: r.destinationID,
                displayName: dst.displayName,
                platformUID: dst.deviceUID.rawValue,
                kind: .physicalOutput,
                availability: .available
            )
            destinations[r.destinationID] = d
            nodeCatalog[NodeID(rawValue: r.destinationID.rawValue)] = .destination(
                DestinationNode(id: r.destinationID, displayName: dst.displayName, capabilities: DestinationCapabilities())
            )
        }

        let graph = RoutingGraph(
            revision: rev,
            executionRevision: self.currentRoutingGraph.executionRevision,
            sourceEntities: sources,
            destinationEntities: destinations,
            routeEntities: routesMap,
            nodeCatalog: nodeCatalog,
            routingPolicy: self.currentRoutingGraph.routingPolicy
        )

        try await applyGraph(
            graph,
            enableAutoRecovery: enableAutoRecovery
        )
    }

    /// Re-evaluates and compiles the active canonical graph against current hardware/process topology.
    /// Preserves user configuration and edge definitions when devices or apps disappear.
    public func reconcileGraph() async throws {
        guard !currentRoutingGraph.routeEntities.isEmpty else { return }

        // 1. Compile canonical routing graph directly into an execution plan
        let plan = try await compiler.compile(
            graph: currentRoutingGraph,
            deviceProvider: deviceProvider,
            processProvider: processProvider
        )

        // 2. Apply execution plan atomically (AudioRuntime diffs against active routes)
        try await runtime.apply(plan)

        // 3. Update route metadata based on typed runtime application
        let plannedRouteIDs = Set(plan.routes.map(\.routeID))
        let updatedRoutes = await updateRouteStates(
            graph: currentRoutingGraph,
            plannedRouteIDs: plannedRouteIDs
        )

        // 4. Commit updated graph state with incremented executionRevision
        self.currentRoutingGraph = try currentRoutingGraph.updatingExecutionMetadata(routeEntities: updatedRoutes)

        // 5. Publish revision update
        await eventBus.publish(GraphRevisionPublished(revision: currentRoutingGraph.revision))
    }

    /// Subscribes to hardware and process lifecycle events on the EventBus for automated recovery.
    public func startAutoRecovery() async {
        guard autoRecoveryTask == nil else { return }
        let stream = await self.eventBus.subscribe()
        autoRecoveryTask = Task { [weak self] in
            for await event in stream {
                guard !Task.isCancelled else { break }
                guard let self else { break }
                await self.handleDomainEvent(event)
            }
        }
    }

    /// Stops observing domain events.
    public func stopAutoRecovery() {
        autoRecoveryTask?.cancel()
        autoRecoveryTask = nil
    }

    private func handleDomainEvent(_ event: any DomainEvent) async {
        switch event {
        case is DeviceAppeared, is DeviceDisappeared, is DevicePropertyChanged,
             is ProcessAppeared, is ProcessDisappeared:
            do {
                try await reconcileGraph()
                self.recoveryAttemptCount = 0
                self.isRecoveryDegraded = false
                self.lastRecoveryError = nil
            } catch {
                self.recoveryAttemptCount += 1
                self.isRecoveryDegraded = true
                self.lastRecoveryError = error
                self.lastFailedRecoveryRevision = currentRoutingGraph.revision
                await eventBus.publish(AutoRecoveryFailed(
                    failedRevision: currentRoutingGraph.revision,
                    affectedRouteIDs: Array(currentRoutingGraph.routeEntities.keys),
                    errorDescription: error.localizedDescription,
                    attemptCount: self.recoveryAttemptCount
                ))
                os.Logger.audio.error("GraphCoordinator auto-recovery reconciliation failed (attempt \(self.recoveryAttemptCount)): \(error)")
            }
        default:
            break
        }
    }

    /// Returns the active canonical routing graph.
    public func activeRoutingGraph() -> RoutingGraph {
        currentRoutingGraph
    }

    /// Tears down all routes and cancels auto-recovery.
    public func stopAll() async {
        stopAutoRecovery()
        await runtime.stopAll()
    }

    // ── Internal Helpers ──

    private func updateRouteStates(
        graph: RoutingGraph,
        plannedRouteIDs: Set<RouteID>
    ) async -> [RouteID: Route] {
        let allProcesses = await processProvider.currentProcesses()
        let allDevices = await deviceProvider.currentDevices()
        var updatedRoutes = graph.routeEntities

        for (routeID, route) in graph.routeEntities {
            var r = route
            if !route.enabled || route.desiredState == .disabled {
                r.markStopped()
            } else if plannedRouteIDs.contains(routeID) {
                if let status = await runtime.routeStatus(for: routeID) {
                    switch status {
                    case .running(let backend):
                        r.actualState = .running
                        r.backend = backend
                        r.failureReason = nil
                        r.failureReasonCode = nil
                        r.retryCount = 0
                        r.lastSuccessfulRevision = graph.revision
                    case .starting(let backend):
                        r.actualState = .starting
                        r.backend = backend
                        r.failureReason = nil
                        r.failureReasonCode = nil
                    case .degraded(let backend, let reason):
                        r.actualState = .degraded
                        r.backend = backend
                        r.failureReason = reason
                    case .recovering(let backend):
                        r.actualState = .recovering
                        r.backend = backend
                    case .stopped:
                        r.markStopped()
                    case .failed(let err, let code):
                        r.actualState = .error
                        r.retryCount += 1
                        r.failureReasonCode = code
                        r.failureReason = err
                        r.backend = nil
                    }
                } else if let executor = await runtime.executor(for: routeID) {
                    r.actualState = await executor.state
                    r.backend = .coreAudioProcessTap
                    r.failureReason = nil
                    r.failureReasonCode = nil
                    r.retryCount = 0
                    r.lastSuccessfulRevision = graph.revision
                } else if let startupErr = await runtime.startupError(for: routeID) {
                    r.actualState = .error
                    r.retryCount += 1
                    r.failureReasonCode = .backendUnavailable
                    r.failureReason = startupErr
                    r.backend = nil
                } else {
                    r.actualState = .error
                    r.retryCount += 1
                    r.failureReasonCode = .backendUnavailable
                    r.failureReason = "Route planned but executor is missing and runtime reported no active status"
                    r.backend = nil
                }
            } else {
                r.actualState = .unavailable
                let (reasonCode, reasonMsg) = determineFailureReason(
                    route: route,
                    sources: graph.sourceEntities,
                    destinations: graph.destinationEntities,
                    allProcesses: allProcesses,
                    allDevices: allDevices
                )
                r.failureReasonCode = reasonCode
                r.failureReason = reasonMsg
            }
            updatedRoutes[routeID] = r
        }
        return updatedRoutes
    }

    private func determineFailureReason(
        route: Route,
        sources: [SourceID: Source],
        destinations: [DestinationID: Destination],
        allProcesses: [ProcessRecord],
        allDevices: [DeviceRecord]
    ) -> (code: RouteFailureReason, message: String) {
        guard let source = sources[route.sourceID] else {
            return (.sourceNotFound, "Source \(route.sourceID) not found in registry")
        }
        guard let destination = destinations[route.destinationID] else {
            return (.destinationNotFound, "Destination \(route.destinationID) not found in registry")
        }

        if !source.capabilities.independentlyRoutable {
            return (.formatIncompatible, "Source \(source.displayName) is not independently routable")
        }

        // Check source process existence & liveness
        if let pid = source.identity.processIdentifier {
            if let proc = allProcesses.first(where: { $0.pid == pid }) {
                if !proc.isRunning {
                    return (.sourceProcessTerminated, "Process \(pid) for source \(source.displayName) is not running")
                }
            } else {
                return (.sourceNotFound, "Process \(pid) for source \(source.displayName) was not found")
            }
        } else if let bundle = source.identity.bundleIdentifier {
            let matching = allProcesses.filter {
                if bundle == "com.apple.Safari" || bundle == "com.apple.WebKit.GPU" {
                    return $0.bundleID?.rawValue == "com.apple.WebKit.GPU"
                }
                return $0.bundleID?.rawValue == bundle
            }
            if matching.isEmpty {
                return (.sourceNotFound, "No process found for source bundle \(bundle)")
            } else if !matching.contains(where: { $0.isRunning }) {
                return (.sourceProcessTerminated, "All processes for source bundle \(bundle) are terminated")
            }
        } else if let devUID = source.identity.stablePlatformIdentifier {
            if let dev = allDevices.first(where: { $0.uid.rawValue == devUID }) {
                if !dev.isAlive {
                    return (.sourceDeviceDisconnected, "Source device \(dev.name) is disconnected")
                }
            } else {
                return (.sourceNotFound, "Source device \(devUID) not found")
            }
        }

        // Check destination device existence & liveness
        let matchedDevice: DeviceRecord? = {
            if let uid = destination.platformUID {
                return allDevices.first(where: { $0.uid.rawValue == uid })
            }
            return allDevices.first(where: { $0.uid.rawValue == destination.displayName || $0.name == destination.displayName })
        }()

        if let dev = matchedDevice {
            if !dev.isAlive {
                return (.destinationDisconnected, "Destination device \(dev.name) is disconnected")
            }
        } else {
            return (.destinationNotFound, "Destination device for \(destination.displayName) not found")
        }

        return (.formatIncompatible, "Route format or parameters could not be negotiated")
    }
}

