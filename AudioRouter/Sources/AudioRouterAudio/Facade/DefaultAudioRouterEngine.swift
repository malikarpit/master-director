import Foundation
import AudioRouterCore
import AudioRouterPlatform
import AudioRouterDiagnostics
import OSLog


/// Concrete actor implementing the public `AudioRouterEngine` facade.
///
/// Orchestrates:
/// 1. Canonical State Store (sources, destinations, routes, revisions)
/// 2. Deterministic Command Validation & Execution
/// 3. Compilation & Runtime Execution Planning
/// 4. Automatic Hardware/Process Lifecycle Recovery
/// 5. Decoupled, On-Demand Audio Meter Streaming
public actor DefaultAudioRouterEngine: AudioRouterEngine {
    // ── Collaborators ──
    private let deviceProvider: any DeviceProviding
    private let processProvider: any ProcessProviding
    private let captureProvider: any CaptureProviding
    private let runtime: any AudioRuntimeControlling
    private let browserProvider: (any BrowserIntegrationProviding)?
    private let compiler: GraphCompiler
    private let eventBus: EventBus
    private let storage: any ConfigurationStoring
    private let handleSanitizer: any HandleSanitizing
    private let permissionManager: CapturePermissionManager
    private let resourceProfiler: ResourceProfiler

    // ── Canonical Domain State ──
    public private(set) var graph: RoutingGraph
    public var sources: [SourceID: Source] { graph.sourceEntities }
    public var destinations: [DestinationID: Destination] { graph.destinationEntities }
    public var routes: [RouteID: Route] { graph.routeEntities }
    private var activePlanID: ExecutionPlanID?
    public private(set) var executionState: ExecutionState
    private var configuration: AudioRouterConfiguration

    public var revision: StateRevision {
        graph.revision
    }

    public var nodeCatalog: [NodeID: GraphNode] {
        graph.nodeCatalog
    }

    /// Advances the logical revision by constructing the next canonical graph state.
    private func advanceRevision() {
        self.graph = RoutingGraph(
            revision: graph.revision.next(),
            executionRevision: graph.executionRevision,
            sourceEntities: graph.sourceEntities,
            destinationEntities: graph.destinationEntities,
            routeEntities: graph.routeEntities,
            nodeCatalog: graph.nodeCatalog,
            routingPolicy: graph.routingPolicy,
            connections: graph.connections
        )
    }

    /// Internal test helper: advances engine revision.
    /// Strictly enforces monotonic progression by rejecting revisions not newer than current.
    internal func setRevision(_ newRevision: StateRevision) throws {
        guard newRevision > self.graph.revision else {
            throw AudioRouterError.staleRevision(applied: newRevision, current: self.graph.revision)
        }
        self.graph = RoutingGraph(
            revision: newRevision,
            executionRevision: graph.executionRevision,
            sourceEntities: graph.sourceEntities,
            destinationEntities: graph.destinationEntities,
            routeEntities: graph.routeEntities,
            nodeCatalog: graph.nodeCatalog,
            routingPolicy: graph.routingPolicy,
            connections: graph.connections
        )
    }

    /// Internal test helper: replaces the node catalog in the canonical graph.
    internal func setNodeCatalog(_ newCatalog: [NodeID: GraphNode]) {
        self.graph = RoutingGraph(
            revision: graph.revision,
            executionRevision: graph.executionRevision,
            sourceEntities: graph.sourceEntities,
            destinationEntities: graph.destinationEntities,
            routeEntities: graph.routeEntities,
            nodeCatalog: newCatalog,
            routingPolicy: graph.routingPolicy,
            connections: graph.connections
        )
    }

    // ── Broadcasters ──
    private let eventBroadcaster: BroadcastStream<AudioRouterEvent>
    private let meterBroadcaster: BroadcastStream<MeterSnapshot>
    private var meterPollingTask: Task<Void, Never>?
    private var autoRecoveryTask: Task<Void, Never>?
    private var browserEventTask: Task<Void, Never>?
    private var permissionMonitoringTask: Task<Void, Never>?
    private var tabSourceIDs: [String: SourceID]
    private var recentDiagnosticEvents: [DiagnosticEvent]
    private let startTime: Date

    public init(
        deviceProvider: any DeviceProviding,
        processProvider: any ProcessProviding,
        captureProvider: any CaptureProviding,
        runtime: any AudioRuntimeControlling,
        browserProvider: (any BrowserIntegrationProviding)? = nil,
        compiler: GraphCompiler = GraphCompiler(),
        eventBus: EventBus = EventBus(),
        storage: any ConfigurationStoring = ConfigurationStorage(),
        handleSanitizer: (any HandleSanitizing)? = nil,
        permissionManager: CapturePermissionManager = CapturePermissionManager()
    ) {
        self.deviceProvider = deviceProvider
        self.processProvider = processProvider
        self.captureProvider = captureProvider
        self.runtime = runtime
        self.browserProvider = browserProvider
        self.compiler = compiler
        self.eventBus = eventBus
        self.storage = storage
        if let handleSanitizer {
            self.handleSanitizer = handleSanitizer
        } else if captureProvider is ProcessTapManager {
            self.handleSanitizer = CoreAudioHandleSanitizer()
        } else {
            self.handleSanitizer = MockHandleSanitizer()
        }
        self.permissionManager = permissionManager
        self.resourceProfiler = ResourceProfiler()

        let defaultPresets = Presets.defaultPresets()
        let activeID = defaultPresets.first(where: { $0.isDefault })?.id ?? defaultPresets[0].id
        self.configuration = AudioRouterConfiguration(activeProfileID: activeID, profiles: defaultPresets)

        self.graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            executionRevision: StateRevision(rawValue: 0),
            sourceEntities: [:],
            destinationEntities: [:],
            routeEntities: [:],
            nodeCatalog: [:],
            routingPolicy: RoutingPolicy()
        )
        self.activePlanID = nil
        self.executionState = .inactive

        let eventStream = BroadcastStream<AudioRouterEvent>()
        self.eventBroadcaster = eventStream

        let meterStream = BroadcastStream<MeterSnapshot>()
        self.meterBroadcaster = meterStream

        self.meterPollingTask = nil
        self.autoRecoveryTask = nil
        self.browserEventTask = nil
        self.permissionMonitoringTask = nil
        self.tabSourceIDs = [:]
        self.recentDiagnosticEvents = []
        self.startTime = Date()
    }

    /// Boots the engine: cleans up orphaned handles, loads configuration, checks permissions, and starts monitoring.
    public func start() async {
        let report = await handleSanitizer.sanitize()
        if report.hasReclaimedHandles {
            recordDiagnostic(.info, "Reclaimed \(report.destroyedTapsCount) taps and \(report.destroyedAggregatesCount) aggregates from prior session")
        }

        if let loaded = try? await storage.load() {
            self.configuration = loaded
        }
        await reconcilePlatformStateInternal()

        let perm = await permissionManager.currentState()
        if perm == .denied || perm == .restricted {
            self.executionState = .degraded(reason: "Audio Capture Permission Required")
        } else {
            self.executionState = .active
        }

        startPermissionMonitoring()
        startAutoRecovery()
        startBrowserEventMonitoring()
    }

    /// Shuts down the engine, cancels background tasks, and cleans up active routes.
    public func stop() async {
        permissionMonitoringTask?.cancel()
        permissionMonitoringTask = nil
        browserEventTask?.cancel()
        browserEventTask = nil
        autoRecoveryTask?.cancel()
        autoRecoveryTask = nil
        stopMeterPolling()
        do {
            try await runtime.apply(ExecutionPlan(id: ExecutionPlanID(), revision: revision, routes: []))
            executionState = .inactive
        } catch {
            os.Logger.engine.error("Engine stop: failed to drain active routes from runtime: \(error)")
            recordDiagnostic(.error, "Shutdown teardown failed: \(error)")
            executionState = .degraded(reason: "Shutdown incomplete: \(error.localizedDescription)")
        }
    }

    private func startPermissionMonitoring() {
        permissionMonitoringTask?.cancel()
        permissionMonitoringTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.permissionManager.observeStatusChanges()
            for await status in stream {
                guard !Task.isCancelled else { break }
                await self.handlePermissionStatusChange(status)
            }
        }
    }

    private func handlePermissionStatusChange(_ status: PermissionAuthorizationStatus) async {
        if status.isOperational {
            if case .degraded = executionState {
                recordDiagnostic(.info, "Capture permission granted. Re-arming execution routes.")
                self.executionState = .active
                await reconcilePlatformStateInternal()
            }
        } else if status == .denied || status == .restricted {
            if executionState == .active {
                recordDiagnostic(.warning, "Capture permission revoked. Entering degraded mode.")
                self.executionState = .degraded(reason: "Audio Capture Permission Required")
                do {
                    try await runtime.apply(ExecutionPlan(id: ExecutionPlanID(), revision: revision, routes: []))
                } catch {
                    os.Logger.engine.error("Permission teardown: failed to drain routes from runtime: \(error)")
                    recordDiagnostic(.error, "Permission revocation teardown failed: \(error)")
                    self.executionState = .degraded(reason: "Teardown failed: \(error.localizedDescription)")
                }
            }
        }
    }

    // ── AudioRouterEngine Protocol Implementation ──

    public func snapshot() async -> AudioRouterSnapshot {
        currentSnapshot()
    }

    public func send(_ command: AudioRouterCommand) async throws {
        switch command {
        case .createRoute(let cmd):
            try await handleCreateRoute(cmd)
        case .deleteRoute(let cmd):
            try await handleDeleteRoute(cmd)
        case .setRouteEnabled(let routeID, let enabled):
            try await handleSetRouteEnabled(routeID: routeID, enabled: enabled)
        case .setRouteMuted(let routeID, let isMuted):
            try await handleSetRouteMuted(routeID: routeID, isMuted: isMuted)
        case .setRouteGain(let routeID, let gain):
            try await handleSetRouteGain(routeID: routeID, gain: gain)
        case .setRouteBalance(let routeID, let balance):
            try await handleSetRouteBalance(routeID: routeID, balance: balance)
        case .setRouteChannelMapping(let routeID, let mapping):
            try await handleSetRouteChannelMapping(routeID: routeID, mapping: mapping)
        case .setDefaultDestination(let destinationID):
            try await handleSetDefaultDestination(destinationID)
        case .activateProfile(let profileID):
            try await handleActivateProfile(profileID)
        case .createProfile(let profile):
            try await handleCreateProfile(profile)
        case .updateProfile(let profile):
            try await handleUpdateProfile(profile)
        case .deleteProfile(let profileID):
            try await handleDeleteProfile(profileID)
        case .saveCurrentAsProfile(let name):
            try await handleSaveCurrentAsProfile(name: name)
        case .addNode(let node):
            try await handleAddNode(node)
        case .removeNode(let nodeID):
            try await handleRemoveNode(nodeID)
        case .addConnection(let connection):
            try await handleAddConnection(connection)
        case .removeConnection(let connectionID):
            try await handleRemoveConnection(connectionID)
        case .updateConnection(let connection):
            try await handleUpdateConnection(connection)
        case .reconcilePlatformState:
            await reconcilePlatformStateInternal()
        }
    }

    nonisolated public func events() -> AsyncStream<AudioRouterEvent> {
        eventBroadcaster.subscribe()
    }

    nonisolated public func meters() -> AsyncStream<MeterSnapshot> {
        let stream = meterBroadcaster.subscribe()
        Task { [weak self] in
            await self?.ensureMeterPollingStarted()
        }
        return stream
    }

    /// Transactionally applies a canonical RoutingGraph to the engine and its active audio runtime.
    /// Rejects externally applied graphs whose logical revision is not strictly newer than current revision.
    public func apply(_ graph: RoutingGraph) async throws {
        guard graph.revision > self.graph.revision else {
            throw AudioRouterError.staleRevision(applied: graph.revision, current: self.graph.revision)
        }
        let previousGraph = self.graph
        self.graph = graph
        do {
            try await compileAndApplyCurrentGraph()
            broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
        } catch {
            self.graph = previousGraph
            throw error
        }
    }

    /// Explicitly restores or imports an external graph configuration with separate restore semantics,
    /// advancing the logical revision beyond the current revision to guarantee monotonicity.
    public func restoreGraph(_ graph: RoutingGraph) async throws {
        let restoredRevision = max(self.graph.revision.next(), graph.revision)
        let restoredGraph = RoutingGraph(
            revision: restoredRevision,
            executionRevision: self.graph.executionRevision,
            sourceEntities: graph.sourceEntities,
            destinationEntities: graph.destinationEntities,
            routeEntities: graph.routeEntities,
            nodeCatalog: graph.nodeCatalog,
            routingPolicy: graph.routingPolicy,
            connections: graph.connections
        )
        try await apply(restoredGraph)
    }

    public func capabilities() async -> EngineCapabilities {
        .standard
    }

    public func diagnostics() async -> DiagnosticsSnapshot {
        let uptime = Date().timeIntervalSince(startTime)
        let resourceSample = resourceProfiler.sample()
        let activeExecutorsCount = routes.values.filter { $0.enabled && $0.actualState == .running }.count
        let permStatus = await permissionManager.currentState()
        let permRecord = PermissionRecord(
            kind: .systemAudioCapture,
            status: permStatus,
            lastChecked: Date(),
            localizedDescription: "Screen & System Audio Capture"
        )
        let statusString: String
        switch executionState {
        case .active: statusString = "running"
        case .inactive: statusString = "idle"
        case .degraded: statusString = "degraded"
        case .failed: statusString = "failed"
        }

        return DiagnosticsSnapshot(
            backendName: "Native Core Audio",
            engineStatus: statusString,
            activeRouteCount: routes.values.filter { $0.enabled }.count,
            activeExecutors: activeExecutorsCount,
            activeTaps: activeExecutorsCount,
            activeAggregates: activeExecutorsCount,
            cpuUsagePercent: resourceSample.cpuPercent,
            residentMemoryBytes: UInt64(max(0, resourceSample.residentMemoryMB * 1024.0 * 1024.0)),
            threadCount: resourceSample.threadCount,
            openFileDescriptors: resourceProfiler.openFileDescriptorCount(),
            permissions: [permRecord],
            automationEventCount: 0,
            recentEvents: recentDiagnosticEvents,
            engineUptimeSeconds: uptime
        )
    }

    // ── Command Handlers ──

    private func handleCreateRoute(_ cmd: CreateRouteCommand) async throws {
        // 1. Validation Step
        guard cmd.gain.isFinite, (0...2).contains(cmd.gain),
              cmd.balance.isFinite, (-1...1).contains(cmd.balance) else {
            throw AudioRouterError.invalidRoute("Gain must be finite in 0...2 and balance must be finite in -1...1.")
        }
        guard sources[cmd.sourceID] != nil else {
            throw AudioRouterError.sourceUnavailable(cmd.sourceID)
        }
        guard destinations[cmd.destinationID] != nil else {
            throw AudioRouterError.destinationUnavailable(cmd.destinationID)
        }
        if cmd.sourceID.rawValue == cmd.destinationID.rawValue {
            throw AudioRouterError.graphValidationError(.selfLoop(NodeID(rawValue: cmd.sourceID.rawValue)))
        }
        if !isValidChannelMapping(cmd.channelMapping) {
            throw AudioRouterError.graphValidationError(.invalidChannelMapping(RouteID()))
        }

        let previousGraph = self.graph
        let previousPlanID = activePlanID
        let previousExecutionState = executionState

        // 2. Canonical State Mutation (Validated by construction via RoutingGraph.adding(routeEntity:))
        let newRoute = Route(
            id: RouteID(),
            sourceID: cmd.sourceID,
            destinationID: cmd.destinationID,
            enabled: cmd.enabled,
            gain: cmd.gain,
            balance: cmd.balance,
            channelMapping: cmd.channelMapping,
            desiredState: .active,
            actualState: .idle
        )
        self.graph = try self.graph.adding(routeEntity: newRoute)

        // 3. Compile & Install Execution Plan
        do {
            try await compileAndApplyCurrentGraph()
        } catch {
            self.graph = previousGraph
            activePlanID = previousPlanID
            executionState = previousExecutionState
            throw error
        }

        // 4. Publish Events
        broadcastEvent(.routeChanged(newRoute))
        broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
    }

    private func handleDeleteRoute(_ cmd: DeleteRouteCommand) async throws {
        guard routes[cmd.routeID] != nil else {
            throw AudioRouterError.routeNotFound(cmd.routeID)
        }

        let previousGraph = self.graph
        let previousPlanID = activePlanID
        let previousExecutionState = executionState

        self.graph = try self.graph.removing(route: cmd.routeID)

        do {
            try await compileAndApplyCurrentGraph()
        } catch {
            self.graph = previousGraph
            activePlanID = previousPlanID
            executionState = previousExecutionState
            throw error
        }

        broadcastEvent(.routeRemoved(cmd.routeID))
        broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
    }

    private func handleSetRouteEnabled(routeID: RouteID, enabled: Bool) async throws {
        guard var route = routes[routeID] else {
            throw AudioRouterError.routeNotFound(routeID)
        }
        let previousGraph = self.graph
        let previousPlanID = activePlanID
        let previousExecutionState = executionState

        route.enabled = enabled
        route.desiredState = enabled ? .active : .disabled
        if !enabled {
            route.markStopped()
        }
        self.graph = try self.graph.updating(routeEntity: route)

        do {
            try await compileAndApplyCurrentGraph()
        } catch {
            self.graph = previousGraph
            activePlanID = previousPlanID
            executionState = previousExecutionState
            throw error
        }
        if let currentRoute = routes[routeID] {
            broadcastEvent(.routeChanged(currentRoute))
        }
        broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
    }

    private func handleSetRouteMuted(routeID: RouteID, isMuted: Bool) async throws {
        guard let currentRoute = routes[routeID] else {
            throw AudioRouterError.routeNotFound(routeID)
        }

        var updatedConfig = currentRoute.configuration
        updatedConfig.isMuted = isMuted

        // 1. Transactionally apply to active runtime executor first
        if let exec = await runtime.executor(for: routeID) {
            try exec.updateConfiguration(updatedConfig)
        }

        // 2. Commit canonical route & advance revision atomically only after executor application succeeds
        var updatedRoute = currentRoute
        updatedRoute.isMuted = isMuted
        self.graph = try self.graph.updating(routeEntity: updatedRoute)

        broadcastEvent(.routeChanged(updatedRoute))
        broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
    }

    private func handleSetRouteGain(routeID: RouteID, gain: Float) async throws {
        guard gain.isFinite, (0...2).contains(gain) else {
            throw AudioRouterError.graphValidationError(.invalidRouteParameters(routeID))
        }
        guard let currentRoute = routes[routeID] else {
            throw AudioRouterError.routeNotFound(routeID)
        }

        var updatedConfig = currentRoute.configuration
        updatedConfig.gain = gain

        // 1. Transactionally apply to active runtime executor first
        if let exec = await runtime.executor(for: routeID) {
            try exec.updateConfiguration(updatedConfig)
        }

        // 2. Commit canonical route & advance revision atomically only after executor application succeeds
        var updatedRoute = currentRoute
        updatedRoute.gain = gain
        self.graph = try self.graph.updating(routeEntity: updatedRoute)

        broadcastEvent(.routeChanged(updatedRoute))
        broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
    }

    private func handleSetRouteBalance(routeID: RouteID, balance: Float) async throws {
        guard balance.isFinite, (-1...1).contains(balance) else {
            throw AudioRouterError.graphValidationError(.invalidRouteParameters(routeID))
        }
        guard let currentRoute = routes[routeID] else {
            throw AudioRouterError.routeNotFound(routeID)
        }

        var updatedConfig = currentRoute.configuration
        updatedConfig.pan = balance

        // 1. Transactionally apply to active runtime executor first
        if let exec = await runtime.executor(for: routeID) {
            try exec.updateConfiguration(updatedConfig)
        }

        // 2. Commit canonical route & advance revision atomically only after executor application succeeds
        var updatedRoute = currentRoute
        updatedRoute.balance = balance
        self.graph = try self.graph.updating(routeEntity: updatedRoute)

        broadcastEvent(.routeChanged(updatedRoute))
        broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
    }

    private func handleSetRouteChannelMapping(routeID: RouteID, mapping: ChannelMapping) async throws {
        guard var route = routes[routeID] else {
            throw AudioRouterError.routeNotFound(routeID)
        }
        guard isValidChannelMapping(mapping) else {
            throw AudioRouterError.graphValidationError(.invalidChannelMapping(routeID))
        }
        let previousGraph = self.graph
        let previousPlanID = activePlanID
        let previousExecutionState = executionState

        route.channelMapping = mapping
        self.graph = try self.graph.updating(routeEntity: route)

        do {
            try await compileAndApplyCurrentGraph()
        } catch {
            self.graph = previousGraph
            activePlanID = previousPlanID
            executionState = previousExecutionState
            throw error
        }
        broadcastEvent(.routeChanged(route))
        broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
    }

    private func isValidChannelMapping(_ mapping: ChannelMapping) -> Bool {
        !mapping.mappings.isEmpty && mapping.mappings.allSatisfy { channelMap in
            channelMap.inputChannel >= 0 &&
            channelMap.outputChannel >= 0 &&
            channelMap.gain.isFinite
        }
    }

    private func handleSetDefaultDestination(_ destinationID: DestinationID?) async throws {
        let newPolicy = RoutingPolicy(defaultDestinationID: destinationID)
        self.graph = try self.graph.updating(routingPolicy: newPolicy)
        broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
    }

    public func resolveSource(selector: SourceSelector) -> Source? {
        resolveSource(selector: selector, from: sources)
    }

    public func resolveSource(selector: SourceSelector, from sourceDict: [SourceID: Source]) -> Source? {
        struct RankedSource {
            let source: Source
            let tier: Int
        }

        var candidates: [RankedSource] = []

        for src in sourceDict.values {
            let isAvail = src.availability.isAvailable
            let tier: Int?
            switch selector {
            case .bundleID(let bundleID):
                if src.identity.bundleIdentifier == bundleID {
                    tier = isAvail ? 1 : 4
                } else if src.displayName == bundleID {
                    tier = isAvail ? 2 : 5
                } else if src.displayName.localizedCaseInsensitiveContains(bundleID) {
                    tier = isAvail ? 3 : 6
                } else {
                    tier = nil
                }
            case .processName(let name):
                if src.displayName.localizedCaseInsensitiveCompare(name) == .orderedSame {
                    tier = isAvail ? 1 : 4
                } else if let bID = src.identity.bundleIdentifier, bID.localizedCaseInsensitiveContains(name) {
                    tier = isAvail ? 2 : 5
                } else if src.displayName.localizedCaseInsensitiveContains(name) {
                    tier = isAvail ? 3 : 6
                } else {
                    tier = nil
                }
            case .browserTab(let origin, let titlePattern):
                guard src.identity.identityScope == .browserTab else {
                    tier = nil
                    break
                }
                var matches = true
                if let origin, let tabOrigin = src.identity.browserIdentity?.origin, !tabOrigin.localizedCaseInsensitiveContains(origin) {
                    matches = false
                }
                if let titlePattern, let tabTitle = src.identity.browserIdentity?.title, !tabTitle.localizedCaseInsensitiveContains(titlePattern) {
                    matches = false
                }
                tier = matches ? (isAvail ? 1 : 4) : nil
            case .systemDefault:
                tier = isAvail ? 1 : 4
            }

            if let tier {
                candidates.append(RankedSource(source: src, tier: tier))
            }
        }

        return candidates.min { a, b in
            if a.tier != b.tier {
                return a.tier < b.tier
            }
            return a.source.id.rawValue.uuidString < b.source.id.rawValue.uuidString
        }?.source
    }

    public func resolveDestination(selector: DestinationSelector) -> Destination? {
        resolveDestination(selector: selector, from: destinations)
    }

    public func resolveDestination(selector: DestinationSelector, from destDict: [DestinationID: Destination]) -> Destination? {
        struct RankedDestination {
            let destination: Destination
            let tier: Int
        }

        var candidates: [RankedDestination] = []
        let defaultDstID = self.graph.defaultDestinationID

        for dst in destDict.values {
            let isAvail = dst.availability.isAvailable
            let tier: Int?
            switch selector {
            case .deviceUID(let uid):
                if dst.platformUID == uid {
                    tier = isAvail ? 1 : 4
                } else if dst.displayName == uid {
                    tier = isAvail ? 2 : 5
                } else if dst.displayName.localizedCaseInsensitiveContains(uid) {
                    tier = isAvail ? 3 : 6
                } else {
                    tier = nil
                }
            case .deviceName(let name):
                if dst.displayName.localizedCaseInsensitiveCompare(name) == .orderedSame {
                    tier = isAvail ? 1 : 4
                } else if dst.displayName.localizedCaseInsensitiveContains(name) {
                    tier = isAvail ? 2 : 5
                } else {
                    tier = nil
                }
            case .transportType(let transport):
                if dst.capabilities.transportType == transport {
                    tier = isAvail ? 1 : 4
                } else {
                    tier = nil
                }
            case .systemDefaultOutput:
                if let defaultDstID, dst.id == defaultDstID {
                    tier = isAvail ? 1 : 3
                } else {
                    tier = isAvail ? 2 : 4
                }
            }

            if let tier {
                candidates.append(RankedDestination(destination: dst, tier: tier))
            }
        }

        return candidates.min { a, b in
            if a.tier != b.tier {
                return a.tier < b.tier
            }
            return a.destination.id.rawValue.uuidString < b.destination.id.rawValue.uuidString
        }?.destination
    }

    /// Deterministically derives a stable SourceID from a RouteIntent UUID.
    /// Uses tag 'S' (0x53) to guarantee it never collides with dormant DestinationID.
    public static func stableDormantSourceID(for intentID: UUID) -> SourceID {
        var bytes = intentID.uuid
        bytes.0 ^= 0x53
        return SourceID(rawValue: UUID(uuid: bytes))
    }

    /// Deterministically derives a stable DestinationID from a RouteIntent UUID.
    /// Uses tag 'D' (0x44) to guarantee it never collides with dormant SourceID.
    public static func stableDormantDestinationID(for intentID: UUID) -> DestinationID {
        var bytes = intentID.uuid
        bytes.0 ^= 0x44
        return DestinationID(rawValue: UUID(uuid: bytes))
    }

    private func handleActivateProfile(_ profileID: ProfileID) async throws {
        guard let profile = configuration.profiles.first(where: { $0.id == profileID }) else {
            throw AudioRouterError.profileNotFound(profileID)
        }
        try profile.validate()

        // 1. Snapshot previous state for transactional rollback (Gate 6)
        let previousGraph = self.graph
        let previousPlanID = self.activePlanID
        let previousExecutionState = self.executionState
        let previousActiveProfileID = self.configuration.activeProfileID

        // 2. Reconcile profile intents against live sources and destinations
        var candidateSources = self.graph.sourceEntities
        var candidateDestinations = self.graph.destinationEntities
        var candidateRoutes: [RouteID: Route] = [:]
        // Candidate node catalog merges current catalog with dormant endpoint nodes (P1-D)
        var candidateNodeCatalog = self.graph.nodeCatalog
        for intent in profile.routingIntent {
            let source: Source
            if let resolved = resolveSource(selector: intent.sourceSelector, from: candidateSources) {
                source = resolved
            } else {
                let displayName: String
                let bundleID: String?
                switch intent.sourceSelector {
                case .bundleID(let bid):
                    displayName = bid
                    bundleID = bid
                case .processName(let name):
                    displayName = name
                    bundleID = nil
                case .browserTab(_, let title):
                    displayName = title ?? "Dormant Tab"
                    bundleID = nil
                case .systemDefault:
                    displayName = "System Default"
                    bundleID = nil
                }
                // P1-C: derive stable SourceID from intent.id so identity survives
                // multiple profile activations without creating duplicate registrations.
                let dormantSrcID = Self.stableDormantSourceID(for: intent.id)
                let dormantSrc = Source(
                    id: dormantSrcID,
                    displayName: displayName,
                    kind: .application,
                    identity: SourceIdentity(bundleIdentifier: bundleID),
                    availability: .unavailable(reason: .processTerminated)
                )
                candidateSources[dormantSrc.id] = dormantSrc
                // P1-D: synthesise canonical graph node for dormant source endpoint.
                candidateNodeCatalog[NodeID(rawValue: dormantSrc.id.rawValue)] = .source(
                    SourceNode(id: dormantSrc.id, displayName: dormantSrc.displayName)
                )
                source = dormantSrc
            }

            let destination: Destination
            if let resolved = resolveDestination(selector: intent.destinationSelector, from: candidateDestinations) {
                destination = resolved
            } else {
                let displayName: String
                let uid: String?
                switch intent.destinationSelector {
                case .deviceUID(let u):
                    displayName = u
                    uid = u
                case .deviceName(let name):
                    displayName = name
                    uid = nil
                case .transportType(let t):
                    displayName = "Audio Device (\(t))"
                    uid = nil
                case .systemDefaultOutput:
                    displayName = "Default Output"
                    uid = nil
                }
                // P1-C: derive stable DestinationID from intent.id.
                let dormantDstID = Self.stableDormantDestinationID(for: intent.id)
                let dormantDst = Destination(
                    id: dormantDstID,
                    displayName: displayName,
                    platformUID: uid,
                    kind: .physicalOutput,
                    availability: .unavailable(reason: .deviceDisconnected)
                )
                candidateDestinations[dormantDst.id] = dormantDst
                // P1-D: synthesise canonical graph node for dormant destination endpoint.
                candidateNodeCatalog[NodeID(rawValue: dormantDst.id.rawValue)] = .destination(
                    DestinationNode(id: dormantDst.id, displayName: dormantDst.displayName)
                )
                destination = dormantDst
            }

            let isSourceAvailable = source.availability.isAvailable
            let isDestAvailable = destination.availability.isAvailable
            let isAvailable = isSourceAvailable && isDestAvailable

            let failureReasonCode: RouteFailureReason? = isAvailable ? nil : (!isSourceAvailable ? .sourceProcessTerminated : .destinationDisconnected)
            let failureReason: String? = isAvailable ? nil : (!isSourceAvailable ? "Source application '\(source.displayName)' is not running." : "Destination audio device '\(destination.displayName)' is disconnected.")

            let srcEndpoint = SourceEndpoint(
                id: source.id.rawValue,
                bundleID: BundleID(source.identity.bundleIdentifier ?? "unknown"),
                processObjectID: nil,
                displayName: source.displayName
            )
            let dstEndpoint = DestinationEndpoint(
                id: destination.id.rawValue,
                deviceUID: DeviceUID(destination.platformUID ?? "unknown"),
                displayName: destination.displayName
            )
            let route = Route(
                id: RouteID(rawValue: intent.id),
                sourceID: source.id,
                destinationID: destination.id,
                enabled: intent.isEnabled,
                gain: intent.gain,
                balance: intent.balance,
                channelMapping: intent.channelMapping,
                desiredState: intent.isEnabled ? .active : .disabled,
                actualState: isAvailable ? .idle : .unavailable,
                failureReason: failureReason,
                failureReasonCode: failureReasonCode,
                source: srcEndpoint,
                destination: dstEndpoint
            )
            candidateRoutes[route.id] = route
        }

        // 3. Attempt Compilation of candidate plan
        do {
            let nextRev = revision.next()
            // P1-A: embed full entities so graph is the single authority.
            // P1-D: use candidateNodeCatalog which includes dormant endpoint nodes.
            let canonicalGraph = RoutingGraph(
                revision: nextRev,
                executionRevision: self.graph.executionRevision,
                sourceEntities: candidateSources,
                destinationEntities: candidateDestinations,
                routeEntities: candidateRoutes,
                nodeCatalog: candidateNodeCatalog,
                routingPolicy: self.graph.routingPolicy,
                connections: self.graph.connections
            )

            let plan = try await compiler.compile(
                graph: canonicalGraph,
                deviceProvider: deviceProvider,
                processProvider: processProvider
            )

            try await runtime.apply(plan)

            let plannedRouteIDs = Set(plan.routes.map(\.routeID))
            for (rID, r) in candidateRoutes {
                var updated = r
                if !r.enabled || r.desiredState == .disabled {
                    updated.markStopped()
                } else if plannedRouteIDs.contains(rID) {
                    if let executor = await runtime.executor(for: rID) {
                        updated.actualState = await executor.state
                        updated.backend = (executor is SimulatedRouteExecutor) ? .simulated : .coreAudioProcessTap
                        updated.lastSuccessfulRevision = nextRev
                        updated.retryCount = 0
                        updated.failureReason = nil
                        updated.failureReasonCode = nil
                    } else if let startupErr = await runtime.startupError(for: rID) {
                        updated.actualState = .error
                        updated.retryCount += 1
                        updated.failureReasonCode = .backendUnavailable
                        updated.failureReason = startupErr
                        updated.backend = nil
                    } else if type(of: runtime) == AudioRuntime.self {
                        updated.actualState = .error
                        updated.retryCount += 1
                        updated.failureReasonCode = .backendUnavailable
                        updated.failureReason = "Failed to start route executor in AudioRuntime"
                        updated.backend = nil
                    } else {
                        updated.actualState = .running
                        updated.backend = .simulated
                        updated.lastSuccessfulRevision = nextRev
                        updated.retryCount = 0
                        updated.failureReason = nil
                        updated.failureReasonCode = nil
                    }
                }
                candidateRoutes[rID] = updated
            }

            let finalGraph = RoutingGraph(
                revision: nextRev,
                executionRevision: self.graph.executionRevision,
                sourceEntities: candidateSources,
                destinationEntities: candidateDestinations,
                routeEntities: candidateRoutes,
                nodeCatalog: candidateNodeCatalog,
                routingPolicy: self.graph.routingPolicy,
                connections: self.graph.connections
            )

            // 4. Commit transaction
            self.graph = finalGraph
            self.activePlanID = plan.id
            self.executionState = plan.routes.isEmpty ? .inactive : .active(planID: plan.id)
            self.configuration.activeProfileID = profileID
            try await storage.save(configuration)

            recordDiagnostic(.info, "Profile activated: \(profile.name) (\(profileID))")
            broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
        } catch {
            // 5. Rollback on failure (Gate 6)
            self.graph = previousGraph
            self.activePlanID = previousPlanID
            self.executionState = previousExecutionState
            self.configuration.activeProfileID = previousActiveProfileID
            recordDiagnostic(.error, "Profile activation failed, rolled back to previous plan: \(error)")
            throw error
        }
    }

    private func handleAddNode(_ node: GraphNode) async throws {
        let prevGraph = self.graph
        let candidateGraph = try self.graph.adding(graphNode: node)
        self.graph = candidateGraph

        do {
            try await compileAndApplyCurrentGraph()
            broadcastEvent(.nodeAdded(node))
            broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
        } catch {
            self.graph = prevGraph
            throw error
        }
    }

    private func handleRemoveNode(_ nodeID: NodeID) async throws {
        guard graph.nodeCatalog[nodeID] != nil else { return }
        let prevGraph = self.graph
        let candidateGraph = try self.graph.removing(node: nodeID)
        self.graph = candidateGraph

        do {
            try await compileAndApplyCurrentGraph()
            broadcastEvent(.nodeRemoved(nodeID))
            broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
        } catch {
            self.graph = prevGraph
            throw error
        }
    }

    private func handleAddConnection(_ connection: DAGConnection) async throws {
        let prevGraph = self.graph
        let candidateGraph = try self.graph.adding(connection: connection)
        self.graph = candidateGraph

        do {
            try await compileAndApplyCurrentGraph()
            broadcastEvent(.connectionAdded(connection))
            broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
        } catch {
            self.graph = prevGraph
            throw error
        }
    }

    private func handleRemoveConnection(_ connectionID: UUID) async throws {
        let prevGraph = self.graph
        let candidateGraph = try self.graph.removing(connectionID: connectionID)
        self.graph = candidateGraph

        do {
            try await compileAndApplyCurrentGraph()
            broadcastEvent(.connectionRemoved(connectionID))
            broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
        } catch {
            self.graph = prevGraph
            throw error
        }
    }

    private func handleUpdateConnection(_ connection: DAGConnection) async throws {
        let prevGraph = self.graph
        let candidateGraph = try self.graph.updating(connection: connection)
        self.graph = candidateGraph

        do {
            try await compileAndApplyCurrentGraph()
            broadcastEvent(.connectionUpdated(connection))
            broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
        } catch {
            self.graph = prevGraph
            throw error
        }
    }

    private func handleCreateProfile(_ profile: Profile) async throws {
        try profile.validate()
        if let idx = configuration.profiles.firstIndex(where: { $0.id == profile.id }) {
            configuration.profiles[idx] = profile
        } else {
            configuration.profiles.append(profile)
        }
        advanceRevision()
        try await storage.save(configuration)
        broadcastEvent(.stateChanged(revision: revision, snapshot: currentSnapshot()))
    }

    private func handleUpdateProfile(_ profile: Profile) async throws {
        try profile.validate()
        guard let idx = configuration.profiles.firstIndex(where: { $0.id == profile.id }) else {
            throw AudioRouterError.profileNotFound(profile.id)
        }
        configuration.profiles[idx] = profile
        advanceRevision()
        try await storage.save(configuration)
        broadcastEvent(.stateChanged(revision: revision, snapshot: currentSnapshot()))
    }

    private func handleDeleteProfile(_ profileID: ProfileID) async throws {
        guard let idx = configuration.profiles.firstIndex(where: { $0.id == profileID }) else {
            throw AudioRouterError.profileNotFound(profileID)
        }
        let profile = configuration.profiles[idx]
        guard !profile.isDefault else {
            throw AudioRouterError.invalidProfile("Cannot delete default profile.")
        }
        configuration.profiles.remove(at: idx)
        if configuration.activeProfileID == profileID {
            let fallbackID = configuration.profiles.first(where: { $0.isDefault })?.id ?? configuration.profiles.first?.id ?? ProfileID()
            configuration.activeProfileID = fallbackID
        }
        advanceRevision()
        try await storage.save(configuration)
        broadcastEvent(.stateChanged(revision: revision, snapshot: currentSnapshot()))
    }

    private func handleSaveCurrentAsProfile(name: String) async throws {
        var intents: [RouteIntent] = []
        for route in routes.values {
            guard let src = sources[route.sourceID],
                  let dst = destinations[route.destinationID] else { continue }
            let srcSelector: SourceSelector
            if let bid = src.identity.bundleIdentifier, !bid.isEmpty {
                srcSelector = .bundleID(bid)
            } else {
                srcSelector = .processName(src.displayName)
            }
            let dstSelector: DestinationSelector
            if let uid = dst.platformUID, !uid.isEmpty {
                dstSelector = .deviceUID(uid)
            } else {
                dstSelector = .deviceName(dst.displayName)
            }
            let intent = RouteIntent(
                sourceSelector: srcSelector,
                destinationSelector: dstSelector,
                gain: route.gain,
                balance: route.balance,
                isMuted: route.isMuted,
                isEnabled: route.enabled,
                channelMapping: route.channelMapping
            )
            intents.append(intent)
        }
        let newProfile = Profile(
            name: name,
            isDefault: false,
            routingIntent: intents,
            createdAt: Date(),
            updatedAt: Date()
        )
        try newProfile.validate()
        configuration.profiles.append(newProfile)
        configuration.activeProfileID = newProfile.id
        advanceRevision()
        try await storage.save(configuration)
        broadcastEvent(.stateChanged(revision: revision, snapshot: currentSnapshot()))
    }

    // ── Platform Synchronization & Auto-Recovery ──

    public func reconcilePlatformStateInternal() async {
        let hardwareDevices = await deviceProvider.currentDevices()
        let applications = await processProvider.applications()

        var candidateDestinations = self.graph.destinationEntities
        var candidateSources = self.graph.sourceEntities
        var candidateRoutes = self.graph.routeEntities
        let candidateCatalog = self.graph.nodeCatalog

        // 1. Reconcile Destinations
        for dev in hardwareDevices where dev.direction == .output {
            if let existing = candidateDestinations.values.first(where: {
                $0.platformUID == dev.uid.rawValue ||
                ($0.platformUID == nil && $0.displayName == dev.name)
            }) {
                let updated = Destination(
                    id: existing.id,
                    displayName: dev.name,
                    platformUID: dev.uid.rawValue,
                    kind: existing.kind,
                    capabilities: existing.capabilities,
                    availability: dev.isAlive ? .available : .unavailable(reason: .deviceDisconnected)
                )
                candidateDestinations[existing.id] = updated
            } else {
                let newDest = Destination(
                    id: DestinationID(),
                    displayName: dev.name,
                    platformUID: dev.uid.rawValue,
                    kind: .physicalOutput,
                    capabilities: DestinationCapabilities(
                        outputChannelCount: dev.outputChannelCount,
                        supportedSampleRates: [dev.nominalSampleRate]
                    ),
                    availability: dev.isAlive ? Availability.available : Availability.unavailable(reason: .deviceDisconnected)
                )
                candidateDestinations[newDest.id] = newDest
                broadcastEvent(.destinationAdded(newDest))
            }
        }

        // Mark missing destinations as unavailable
        for (destID, dest) in candidateDestinations {
            if !hardwareDevices.contains(where: {
                $0.uid.rawValue == dest.platformUID && $0.isAlive
            }) {
                var updated = dest
                updated.availability = Availability.unavailable(reason: .deviceDisconnected)
                candidateDestinations[destID] = updated
            }
        }

        // 2. Reconcile Sources
        for app in applications {
            if let existing = candidateSources.values.first(where: { $0.identity.bundleIdentifier == app.bundleID.rawValue }) {
                let updated = Source(
                    id: existing.id,
                    displayName: app.displayName,
                    kind: existing.kind,
                    identity: SourceIdentity(
                        bundleIdentifier: app.bundleID.rawValue,
                        processIdentifier: app.processInstances.first?.pid,
                        identityScope: existing.identity.identityScope
                    ),
                    capabilities: existing.capabilities,
                    format: existing.format,
                    availability: app.isAudioActive ? Availability.available : Availability.unavailable(reason: .hardwareInactive)
                )
                candidateSources[existing.id] = updated
            } else {
                let newSrc = Source(
                    id: SourceID(),
                    displayName: app.displayName,
                    kind: .application,
                    identity: SourceIdentity(
                        bundleIdentifier: app.bundleID.rawValue,
                        processIdentifier: app.processInstances.first?.pid,
                        identityScope: .application
                    ),
                    capabilities: SourceCapabilities(identified: true, independentlyRoutable: true),
                    availability: app.isAudioActive ? Availability.available : Availability.unavailable(reason: .hardwareInactive)
                )
                candidateSources[newSrc.id] = newSrc
                broadcastEvent(.sourceAdded(newSrc))
            }
        }

        // Mark missing application sources as unavailable
        for (srcID, src) in candidateSources where src.kind == .application {
            if let bundleID = src.identity.bundleIdentifier,
               !applications.contains(where: { $0.bundleID.rawValue == bundleID }) {
                var updated = src
                updated.availability = Availability.unavailable(reason: .processTerminated)
                candidateSources[srcID] = updated
            }
        }

        var updatedCatalog: [NodeID: GraphNode] = [:]
        for (nid, node) in candidateCatalog {
            switch node {
            case .bus, .mixer, .splitter, .processor:
                updatedCatalog[nid] = node
            case .source, .destination:
                break
            }
        }
        for (destID, dest) in candidateDestinations {
            updatedCatalog[NodeID(rawValue: destID.rawValue)] = .destination(
                DestinationNode(id: destID, displayName: dest.displayName, capabilities: dest.capabilities)
            )
        }
        for (srcID, src) in candidateSources {
            updatedCatalog[NodeID(rawValue: srcID.rawValue)] = .source(
                SourceNode(id: srcID, displayName: src.displayName, capabilities: src.capabilities)
            )
        }

        // 3. Reconcile Browser Tabs if browserProvider is present
        if let browserProvider {
            let activeIdentities = await browserProvider.activeIdentities()
            for identity in activeIdentities {
                let payload = BrowserTabPayload(
                    tabID: identity.tabID,
                    windowID: identity.windowID,
                    url: identity.url,
                    origin: identity.origin,
                    title: identity.title,
                    isAudible: identity.isAudible
                )
                await handleBrowserIPCMessage(BrowserIPCMessage(method: .tabUpdated, tab: payload))
            }
        }

        // 4. Gate 10 Reconnect Rebinding: If active profile routes were dormant due to disconnected hardware or terminated processes, rebind them
        if let activeProfile = configuration.profiles.first(where: { $0.id == configuration.activeProfileID }) {
            for intent in activeProfile.routingIntent {
                let stableRouteID = RouteID(rawValue: intent.id)
                if let src = resolveSource(selector: intent.sourceSelector, from: candidateSources),
                   let dst = resolveDestination(selector: intent.destinationSelector, from: candidateDestinations),
                   dst.availability == .available,
                   src.availability == .available {
                    let srcEndpoint = SourceEndpoint(
                        id: src.id.rawValue,
                        bundleID: BundleID(src.identity.bundleIdentifier ?? "unknown"),
                        processObjectID: nil,
                        displayName: src.displayName
                    )
                    let dstEndpoint = DestinationEndpoint(
                        id: dst.id.rawValue,
                        deviceUID: DeviceUID(dst.platformUID ?? "unknown"),
                        displayName: dst.displayName
                    )

                    if let existingRoute = candidateRoutes[stableRouteID] {
                        let oldSourceID = existingRoute.sourceID
                        let oldDestID = existingRoute.destinationID

                        // Rebind live endpoints directly into the dormant route, preserving all user configuration and metadata
                        let reconnectedRoute = Route(
                            id: stableRouteID,
                            sourceID: src.id,
                            destinationID: dst.id,
                            enabled: existingRoute.enabled,
                            gain: existingRoute.gain,
                            balance: existingRoute.balance,
                            isMuted: existingRoute.isMuted,
                            muteSource: existingRoute.muteSource,
                            channelMapping: existingRoute.channelMapping,
                            latencyCompensation: existingRoute.latencyCompensation,
                            desiredState: existingRoute.desiredState,
                            actualState: .idle,
                            failureReason: nil,
                            failureReasonCode: nil,
                            backend: existingRoute.backend,
                            retryCount: existingRoute.retryCount,
                            lastSuccessfulRevision: existingRoute.lastSuccessfulRevision,
                            source: srcEndpoint,
                            destination: dstEndpoint
                        )
                        candidateRoutes[stableRouteID] = reconnectedRoute

                        // Clean up dormant source endpoint if no other route in graph references it
                        if oldSourceID != src.id && !candidateRoutes.values.contains(where: { $0.sourceID == oldSourceID }) {
                            if let oldSrc = candidateSources[oldSourceID], !oldSrc.availability.isAvailable {
                                candidateSources.removeValue(forKey: oldSourceID)
                                updatedCatalog.removeValue(forKey: NodeID(rawValue: oldSourceID.rawValue))
                            }
                        }

                        // Clean up dormant destination endpoint if no other route in graph references it
                        if oldDestID != dst.id && !candidateRoutes.values.contains(where: { $0.destinationID == oldDestID }) {
                            if let oldDst = candidateDestinations[oldDestID], !oldDst.availability.isAvailable {
                                candidateDestinations.removeValue(forKey: oldDestID)
                                updatedCatalog.removeValue(forKey: NodeID(rawValue: oldDestID.rawValue))
                            }
                        }
                    } else {
                        // Route does not yet exist: create with stable route ID derived from intent.id
                        let rearmed = Route(
                            id: stableRouteID,
                            sourceID: src.id,
                            destinationID: dst.id,
                            enabled: intent.isEnabled,
                            gain: intent.gain,
                            balance: intent.balance,
                            channelMapping: intent.channelMapping,
                            desiredState: intent.isEnabled ? .active : .disabled,
                            actualState: .idle,
                            source: srcEndpoint,
                            destination: dstEndpoint
                        )
                        candidateRoutes[stableRouteID] = rearmed
                    }
                }
            }
        }

        // Update single authoritative graph
        let hasNewRoutes = candidateRoutes.count != self.graph.routeEntities.count ||
                           !candidateRoutes.keys.allSatisfy { self.graph.routeEntities[$0] != nil }
        let nextLogicalRev = hasNewRoutes ? self.graph.revision.next() : self.graph.revision
        let nextExecRev = hasNewRoutes ? self.graph.executionRevision : StateRevision(rawValue: self.graph.executionRevision.rawValue + 1)

        self.graph = RoutingGraph(
            revision: nextLogicalRev,
            executionRevision: nextExecRev,
            sourceEntities: candidateSources,
            destinationEntities: candidateDestinations,
            routeEntities: candidateRoutes,
            nodeCatalog: updatedCatalog,
            routingPolicy: self.graph.routingPolicy,
            connections: self.graph.connections
        )

        // Recompile and reconcile execution plan
        do {
            try await compileAndApplyCurrentGraph()
        } catch {
            os.Logger.engine.error("Failed to compile/apply graph during platform reconciliation: \(error)")
            self.executionState = .degraded(reason: error.localizedDescription)
            recordDiagnostic(.error, "Platform reconciliation failed: \(error.localizedDescription)")
            broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
        }
    }

    private func compileAndApplyCurrentGraph() async throws {
        do {
            let plan = try await compiler.compile(
                graph: self.graph,
                deviceProvider: deviceProvider,
                processProvider: processProvider
            )

            try await runtime.apply(plan)
            let plannedRouteIDs = Set(plan.routes.map(\.routeID))
            var changedRoutes: [Route] = []
            var updatedRouteEntities = self.graph.routeEntities

            for (routeID, route) in self.graph.routeEntities {
                var updatedRoute = route
                if !route.enabled || route.desiredState == .disabled {
                    updatedRoute.markStopped()
                } else if plannedRouteIDs.contains(routeID) {
                    if let executor = await runtime.executor(for: routeID) {
                        updatedRoute.actualState = await executor.state
                        updatedRoute.backend = (executor is SimulatedRouteExecutor) ? .simulated : .coreAudioProcessTap
                        updatedRoute.failureReason = nil
                        updatedRoute.failureReasonCode = nil
                        updatedRoute.retryCount = 0
                        updatedRoute.lastSuccessfulRevision = revision
                    } else if let startupErr = await runtime.startupError(for: routeID) {
                        updatedRoute.actualState = .error
                        updatedRoute.retryCount += 1
                        updatedRoute.failureReasonCode = .backendUnavailable
                        updatedRoute.failureReason = startupErr
                        updatedRoute.backend = nil
                    } else if type(of: runtime) == AudioRuntime.self {
                        updatedRoute.actualState = .error
                        updatedRoute.retryCount += 1
                        updatedRoute.failureReasonCode = .backendUnavailable
                        updatedRoute.failureReason = "Failed to initialize or start route executor in AudioRuntime"
                        updatedRoute.backend = nil
                    } else {
                        updatedRoute.actualState = .running
                        updatedRoute.backend = .simulated
                        updatedRoute.failureReason = nil
                        updatedRoute.failureReasonCode = nil
                        updatedRoute.retryCount = 0
                        updatedRoute.lastSuccessfulRevision = revision
                    }
                } else {
                    let sourceEntity = self.graph.sourceEntities[route.sourceID]
                    let destEntity = self.graph.destinationEntities[route.destinationID]

                    let failureCode: RouteFailureReason
                    let failureMsg: String

                    if sourceEntity == nil {
                        failureCode = .sourceNotFound
                        failureMsg = "Source endpoint '\(route.sourceID.rawValue)' is not registered in routing graph."
                    } else if let src = sourceEntity, !src.availability.isAvailable {
                        switch src.availability {
                        case .unavailable(let reason):
                            switch reason {
                            case .processTerminated:
                                failureCode = .sourceProcessTerminated
                                failureMsg = "Source application '\(src.displayName)' is not running."
                            case .deviceDisconnected:
                                failureCode = .sourceDeviceDisconnected
                                failureMsg = "Source audio device '\(src.displayName)' is disconnected."
                            case .hardwareInactive:
                                failureCode = .sourceAudioInactive
                                failureMsg = "Source application '\(src.displayName)' audio is inactive."
                            case .permissionDenied:
                                failureCode = .permissionDenied
                                failureMsg = "Audio capture permission was denied for '\(src.displayName)'."
                            case .unknown:
                                failureCode = .unknown
                                failureMsg = "Source '\(src.displayName)' is unavailable."
                            }
                        case .degraded:
                            failureCode = .unknown
                            failureMsg = "Source '\(src.displayName)' is degraded."
                        case .available:
                            failureCode = .unknown
                            failureMsg = "Source '\(src.displayName)' is unavailable."
                        }
                    } else if destEntity == nil {
                        failureCode = .destinationNotFound
                        failureMsg = "Destination endpoint '\(route.destinationID.rawValue)' is not registered in routing graph."
                    } else if let dst = destEntity, !dst.availability.isAvailable {
                        switch dst.availability {
                        case .unavailable(let reason):
                            switch reason {
                            case .deviceDisconnected:
                                failureCode = .destinationDisconnected
                                failureMsg = "Destination audio device '\(dst.displayName)' is disconnected."
                            case .hardwareInactive:
                                failureCode = .destinationInactive
                                failureMsg = "Destination audio device '\(dst.displayName)' is inactive."
                            case .processTerminated:
                                failureCode = .sourceProcessTerminated
                                failureMsg = "Destination application '\(dst.displayName)' is not running."
                            case .permissionDenied:
                                failureCode = .permissionDenied
                                failureMsg = "Audio output permission was denied for '\(dst.displayName)'."
                            case .unknown:
                                failureCode = .unknown
                                failureMsg = "Destination '\(dst.displayName)' is unavailable."
                            }
                        case .degraded:
                            failureCode = .unknown
                            failureMsg = "Destination '\(dst.displayName)' is degraded."
                        case .available:
                            failureCode = .unknown
                            failureMsg = "Destination '\(dst.displayName)' is unavailable."
                        }
                    } else {
                        failureCode = .backendUnavailable
                        failureMsg = "Route cannot be scheduled by the active audio backend."
                    }

                    updatedRoute.markUnavailable(reasonCode: failureCode, details: failureMsg)
                }
                if updatedRoute != route {
                    updatedRouteEntities[routeID] = updatedRoute
                    changedRoutes.append(updatedRoute)
                }
            }
            for route in changedRoutes {
                broadcastEvent(.routeChanged(route))
            }
            self.graph = try self.graph.updatingExecutionMetadata(routeEntities: updatedRouteEntities)
            self.activePlanID = plan.id
            self.executionState = plan.routes.isEmpty ? .inactive : .active(planID: plan.id)
            broadcastEvent(.executionStateChanged(self.executionState))
        } catch {
            self.executionState = .degraded(reason: error.localizedDescription)
            broadcastEvent(.executionStateChanged(self.executionState))
            recordDiagnostic(.error, "Execution plan compilation failed: \(error)")
            throw error
        }
    }

    private func startAutoRecovery() {
        guard autoRecoveryTask == nil else { return }
        autoRecoveryTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.eventBus.subscribe()
            for await event in stream {
                guard !Task.isCancelled else { break }
                switch event {
                case is DeviceAppeared, is DeviceDisappeared, is DevicePropertyChanged,
                     is ProcessAppeared, is ProcessDisappeared:
                    await self.reconcilePlatformStateInternal()
                default:
                    break
                }
            }
        }
    }

    private func startBrowserEventMonitoring() {
        guard let browserProvider, browserEventTask == nil else { return }
        browserEventTask = Task { [weak self] in
            guard let self else { return }
            let stream = browserProvider.events()
            for await message in stream {
                guard !Task.isCancelled else { break }
                await self.handleBrowserIPCMessage(message)
            }
        }
    }

    public func handleBrowserIPCMessage(_ message: BrowserIPCMessage) async {
        switch message.method {
        case .handshake, .heartbeat:
            break

        case .tabOpened, .tabUpdated:
            guard let payload = message.tab else { return }
            let browserIdentity = BrowserSourceIdentity(
                browser: .safari,
                windowID: payload.windowID,
                tabID: payload.tabID,
                origin: payload.origin,
                title: payload.title,
                url: payload.url,
                isAudible: payload.isAudible
            )
            let tabDisplayName = payload.title ?? payload.origin ?? "Safari Tab"

            if let existingSourceID = tabSourceIDs[payload.tabID], var existingSource = sources[existingSourceID] {
                // Update existing source in-place (Gate 5 & 10: Preserves SourceID across mutations!)
                existingSource = Source(
                    id: existingSource.id,
                    displayName: tabDisplayName,
                    kind: existingSource.kind,
                    identity: SourceIdentity(
                        bundleIdentifier: "com.apple.Safari",
                        processIdentifier: existingSource.identity.processIdentifier,
                        stablePlatformIdentifier: "safari.tab.\(payload.tabID)",
                        identityScope: .browserTab,
                        browserIdentity: browserIdentity
                    ),
                    capabilities: SourceCapabilities(
                        identified: true,
                        independentlyRoutable: false,
                        supportsVolumeControl: false
                    ),
                    availability: .available
                )
                do {
                    self.graph = try self.graph.adding(sourceEntity: existingSource)
                } catch {
                    recordDiagnostic(.error, "Failed to update existing source in graph: \(error.localizedDescription)")
                    return
                }
                broadcastEvent(.sourceChanged(existingSource))
                broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
            } else {
                // New tab identity
                let newSourceID = SourceID()
                tabSourceIDs[payload.tabID] = newSourceID
                let parentPID = sources.values.first(where: {
                    $0.identity.bundleIdentifier == "com.apple.Safari" ||
                    $0.identity.bundleIdentifier == "com.apple.WebKit.GPU"
                })?.identity.processIdentifier

                let newSource = Source(
                    id: newSourceID,
                    displayName: tabDisplayName,
                    kind: .application,
                    identity: SourceIdentity(
                        bundleIdentifier: "com.apple.Safari",
                        processIdentifier: parentPID,
                        stablePlatformIdentifier: "safari.tab.\(payload.tabID)",
                        identityScope: .browserTab,
                        browserIdentity: browserIdentity
                    ),
                    capabilities: SourceCapabilities(
                        identified: true,
                        independentlyRoutable: false,
                        supportsVolumeControl: false
                    ),
                    availability: .available
                )
                do {
                    self.graph = try self.graph.adding(sourceEntity: newSource)
                } catch {
                    recordDiagnostic(.error, "Failed to add new source to graph: \(error.localizedDescription)")
                    return
                }
                broadcastEvent(.sourceAdded(newSource))
                broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
            }

        case .tabAudibleChanged:
            guard let payload = message.tab,
                  let existingSourceID = tabSourceIDs[payload.tabID],
                  var existingSource = sources[existingSourceID] else { return }

            let updatedBrowserIdentity = BrowserSourceIdentity(
                browser: .safari,
                windowID: payload.windowID ?? existingSource.identity.browserIdentity?.windowID,
                tabID: payload.tabID,
                origin: payload.origin ?? existingSource.identity.browserIdentity?.origin,
                title: payload.title ?? existingSource.identity.browserIdentity?.title,
                url: payload.url ?? existingSource.identity.browserIdentity?.url,
                isAudible: payload.isAudible
            )
            existingSource = Source(
                id: existingSource.id,
                displayName: existingSource.displayName,
                kind: existingSource.kind,
                identity: SourceIdentity(
                    bundleIdentifier: existingSource.identity.bundleIdentifier,
                    processIdentifier: existingSource.identity.processIdentifier,
                    stablePlatformIdentifier: existingSource.identity.stablePlatformIdentifier,
                    identityScope: existingSource.identity.identityScope,
                    browserIdentity: updatedBrowserIdentity
                ),
                capabilities: existingSource.capabilities,
                availability: existingSource.availability
            )
            do {
                self.graph = try self.graph.adding(sourceEntity: existingSource)
            } catch {
                recordDiagnostic(.error, "Failed to update tab audio state in graph: \(error.localizedDescription)")
                return
            }
            broadcastEvent(.sourceChanged(existingSource))
            broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))

        case .tabClosed:
            if let payload = message.tab,
               let existingSourceID = tabSourceIDs[payload.tabID],
               var existingSource = sources[existingSourceID] {
                // Gate 6: Tab close marks source unavailable while preserving canonical routes
                existingSource.availability = .unavailable(reason: .processTerminated)
                do {
                    self.graph = try self.graph.adding(sourceEntity: existingSource)
                } catch {
                    recordDiagnostic(.error, "Failed to mark closed tab unavailable in graph: \(error.localizedDescription)")
                    return
                }
                do {
                    try await compileAndApplyCurrentGraph()
                } catch {
                    self.executionState = .degraded(reason: error.localizedDescription)
                    recordDiagnostic(.error, "Tab close graph recompilation failed: \(error.localizedDescription)")
                }
                broadcastEvent(.sourceChanged(existingSource))
                broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
            } else if message.tab == nil {
                // All tabs closed / disconnected (e.g. extension reset)
                var candidateSources = self.graph.sourceEntities
                for (_, sourceID) in tabSourceIDs {
                    if var source = candidateSources[sourceID] {
                        source.availability = .unavailable(reason: .processTerminated)
                        candidateSources[sourceID] = source
                    }
                }
                self.graph = RoutingGraph(
                    revision: self.graph.revision.next(),
                    executionRevision: self.graph.executionRevision,
                    sourceEntities: candidateSources,
                    destinationEntities: self.graph.destinationEntities,
                    routeEntities: self.graph.routeEntities,
                    nodeCatalog: self.graph.nodeCatalog,
                    routingPolicy: self.graph.routingPolicy,
                    connections: self.graph.connections
                )
                do {
                    try await compileAndApplyCurrentGraph()
                } catch {
                    self.executionState = .degraded(reason: error.localizedDescription)
                    recordDiagnostic(.error, "Extension reset graph recompilation failed: \(error.localizedDescription)")
                }
                broadcastEvent(.stateChanged(revision: self.graph.revision, snapshot: currentSnapshot()))
            }
        }
    }

    // ── Telemetry & Metering Subsystem ──

    public func ensureMeterPollingStarted() {
        guard meterPollingTask == nil else { return }
        meterPollingTask = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33)) // ~30 Hz cadence
                guard let self else { break }
                let hasSubs = await self.hasMeterSubscribers()
                if !hasSubs {
                    await self.stopMeterPolling()
                    break
                }
                await self.broadcastMeterSnapshot()
            }
        }
    }

    private func stopMeterPolling() {
        meterPollingTask?.cancel()
        meterPollingTask = nil
    }

    private func broadcastMeterSnapshot() async {
        guard meterBroadcaster.subscriberCount > 0 else { return }
        var routeMeters: [RouteID: MeterValue] = [:]

        for (routeID, _) in routes {
            if let exec = await runtime.executor(for: routeID) as? NativeRouteExecutor {
                let reading = exec.currentMeterReading()
                routeMeters[routeID] = MeterValue(
                    peakLinear: reading.peakLinear,
                    rmsLinear: reading.rmsLinear,
                    callbackCount: Int64(reading.callbackCount),
                    framesProcessed: Int64(reading.framesProcessed)
                )
            }
        }

        let snapshot = MeterSnapshot(
            timestamp: DispatchTime.now().uptimeNanoseconds,
            sourceMeters: [:],
            routeMeters: routeMeters,
            destinationMeters: [:]
        )

        meterBroadcaster.yield(snapshot)
    }

    public func hasMeterSubscribers() -> Bool {
        meterBroadcaster.subscriberCount > 0
    }

    private func broadcastEvent(_ event: AudioRouterEvent) {
        eventBroadcaster.yield(event)
    }

    private func recordDiagnostic(_ severity: DiagnosticSeverity, _ message: String) {
        let ev = DiagnosticEvent(severity: severity, message: message)
        recentDiagnosticEvents.append(ev)
        if recentDiagnosticEvents.count > 100 {
            recentDiagnosticEvents.removeFirst()
        }
        broadcastEvent(.diagnostic(ev))
    }

    private func currentSnapshot() -> AudioRouterSnapshot {
        AudioRouterSnapshot(
            revision: graph.revision,
            executionRevision: graph.executionRevision,
            sources: Array(graph.sourceEntities.values),
            destinations: Array(graph.destinationEntities.values),
            routes: Array(graph.routeEntities.values),
            graph: graph,
            execution: executionState,
            activeProfileID: configuration.activeProfileID,
            profiles: configuration.profiles,
            nodes: Array(graph.nodeCatalog.values)
        )
    }

    public func currentConfiguration() -> AudioRouterConfiguration {
        configuration
    }

    public func setConfiguration(_ config: AudioRouterConfiguration) {
        self.configuration = config
    }

    // ── Internal Testing Injection Helpers ──

    /// Injects a source entity into the canonical graph with full structural validation. Internal test-only helper.
    internal func injectSource(_ source: Source) throws {
        self.graph = try graph.adding(sourceEntity: source)
    }

    /// Injects a destination entity into the canonical graph with full structural validation. Internal test-only helper.
    internal func injectDestination(_ destination: Destination) throws {
        self.graph = try graph.adding(destinationEntity: destination)
    }

    /// Injects or updates a route entity in the canonical graph with full structural and endpoint validation. Internal test-only helper.
    internal func injectRoute(_ route: Route) throws {
        if graph.routeEntities[route.id] != nil {
            self.graph = try graph.updating(routeEntity: route)
        } else {
            self.graph = try graph.adding(routeEntity: route)
        }
    }
}

extension DefaultAudioRouterEngine {
    /// Factory creating a live production engine wired with hardware HAL registries,
    /// CATap capture managers, aggregate device managers, and real-time audio runtime.
    public static func live() -> DefaultAudioRouterEngine {
        let eventBus = EventBus()
        let deviceRegistry = CoreAudioDeviceRegistry(eventBus: eventBus)
        let processRegistry = CoreAudioProcessRegistry(eventBus: eventBus)
        let permManager = CapturePermissionManager()
        let tapManager = ProcessTapManager(permissionManager: permManager)
        let aggregateManager = AggregateDeviceManager()
        let runtime = AudioRuntime(tapManager: tapManager, aggregateManager: aggregateManager, eventBus: eventBus)
        let safariService = SafariIntegrationService()
        return DefaultAudioRouterEngine(
            deviceProvider: deviceRegistry,
            processProvider: processRegistry,
            captureProvider: tapManager,
            runtime: runtime,
            browserProvider: safariService,
            compiler: GraphCompiler(),
            eventBus: eventBus,
            handleSanitizer: CoreAudioHandleSanitizer(),
            permissionManager: permManager
        )
    }
}
