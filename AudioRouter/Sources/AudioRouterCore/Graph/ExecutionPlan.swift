import Foundation
// ── M11 Execution Contracts ──

/// Runtime binding for an audio source process.
public struct SourceBinding: Sendable, Hashable, Codable {
    public let sourceID: SourceID
    public let processObjectID: PlatformObjectHandle
    public let bundleID: String

    public init(sourceID: SourceID, processObjectID: PlatformObjectHandle, bundleID: String = "") {
        self.sourceID = sourceID
        self.processObjectID = processObjectID
        self.bundleID = bundleID
    }
}

/// Runtime binding for a physical/virtual audio destination device.
public struct DestinationBinding: Sendable, Hashable, Codable {
    public let destinationID: DestinationID
    public let deviceUID: String
    public let sampleRate: Double

    public init(destinationID: DestinationID, deviceUID: String, sampleRate: Double = 44100.0) {
        self.destinationID = destinationID
        self.deviceUID = deviceUID
        self.sampleRate = sampleRate
    }
}

/// DSP or adapter processing parameters for execution.
public struct ProcessingChain: Sendable, Hashable, Codable {
    public let gain: Float
    public let balance: Float
    public let isMuted: Bool
    public let requiresSampleRateConversion: Bool
    public let requiresChannelConversion: Bool
    public let requiresClockDriftManagement: Bool

    public init(
        gain: Float = 1.0,
        balance: Float = 0.0,
        isMuted: Bool = false,
        requiresSampleRateConversion: Bool = false,
        requiresChannelConversion: Bool = false,
        requiresClockDriftManagement: Bool = false
    ) {
        self.gain = gain
        self.balance = balance
        self.isMuted = isMuted
        self.requiresSampleRateConversion = requiresSampleRateConversion
        self.requiresChannelConversion = requiresChannelConversion
        self.requiresClockDriftManagement = requiresClockDriftManagement
    }
}

/// A compiled, executable route representation.
public struct RouteExecution: Sendable, Hashable, Identifiable {
    public let id: RouteID
    public let routeID: RouteID
    public let sourceBinding: SourceBinding
    public let destinationBinding: DestinationBinding
    public let processing: ProcessingChain

    public init(
        routeID: RouteID,
        sourceBinding: SourceBinding,
        destinationBinding: DestinationBinding,
        processing: ProcessingChain = ProcessingChain()
    ) {
        self.id = routeID
        self.routeID = routeID
        self.sourceBinding = sourceBinding
        self.destinationBinding = destinationBinding
        self.processing = processing
    }
}

/// Adapter specification for format conversion, clock drift, or channel mapping.
public struct ExecutionAdapter: Sendable, Hashable, Identifiable {
    public let id: AdapterID
    public let name: String
    public let description: String

    public init(id: AdapterID = AdapterID(), name: String, description: String = "") {
        self.id = id
        self.name = name
        self.description = description
    }
}

/// Everything needed by an execution backend to execute a single route (Internal Spec).
public struct RouteExecutionSpec: Sendable, Identifiable, Hashable {
    public let routeID: RouteID
    public let processObjectID: PlatformObjectHandle
    public let outputDevice: DeviceRecord
    public let sourceFormat: AudioFormatDescriptor
    public let destinationFormat: AudioFormatDescriptor
    public let processingFormat: AudioFormatDescriptor
    public var configuration: RouteConfiguration
    public var id: RouteID { routeID }

    public init(
        routeID: RouteID,
        processObjectID: PlatformObjectHandle,
        outputDevice: DeviceRecord,
        sourceFormat: AudioFormatDescriptor = .standardProcessing,
        destinationFormat: AudioFormatDescriptor? = nil,
        processingFormat: AudioFormatDescriptor? = nil,
        configuration: RouteConfiguration = RouteConfiguration()
    ) {
        self.routeID = routeID
        self.processObjectID = processObjectID
        self.outputDevice = outputDevice
        self.sourceFormat = sourceFormat
        let effectiveDest = destinationFormat ?? outputDevice.outputFormat
        self.destinationFormat = effectiveDest
        self.processingFormat = processingFormat ?? effectiveDest
        self.configuration = configuration
    }
}

/// Shared source capture execution specification (Phase 3).
/// Identifies a single process or hardware capture point shared by one or more routes.
public struct SharedSourceExecution: Sendable, Hashable, Identifiable {
    public let id: PlatformObjectHandle
    public let sourceID: SourceID
    public let processObjectID: PlatformObjectHandle
    public let bundleID: String
    public let captureFormat: AudioFormatDescriptor
    public let muteSource: Bool
    public let routeIDs: Set<RouteID>

    public init(
        sourceID: SourceID,
        processObjectID: PlatformObjectHandle,
        bundleID: String = "",
        captureFormat: AudioFormatDescriptor = .standardProcessing,
        muteSource: Bool = false,
        routeIDs: Set<RouteID> = []
    ) {
        self.id = processObjectID
        self.sourceID = sourceID
        self.processObjectID = processObjectID
        self.bundleID = bundleID
        self.captureFormat = captureFormat
        self.muteSource = muteSource
        self.routeIDs = routeIDs
    }
}

/// Shared destination output execution specification (Phase 3).
/// Identifies a single physical/virtual destination device shared by one or more routes.
public struct SharedDestinationExecution: Sendable, Hashable, Identifiable {
    public let id: DeviceUID
    public let destinationID: DestinationID
    public let deviceUID: DeviceUID
    public let outputDevice: DeviceRecord
    public let outputFormat: AudioFormatDescriptor
    public let routeIDs: Set<RouteID>

    public init(
        destinationID: DestinationID,
        deviceUID: DeviceUID,
        outputDevice: DeviceRecord,
        outputFormat: AudioFormatDescriptor? = nil,
        routeIDs: Set<RouteID> = []
    ) {
        self.id = deviceUID
        self.destinationID = destinationID
        self.deviceUID = deviceUID
        self.outputDevice = outputDevice
        self.outputFormat = outputFormat ?? outputDevice.outputFormat
        self.routeIDs = routeIDs
    }
}

/// Route-specific binding linking a shared source to a shared destination (Phase 3).
public struct RouteBinding: Sendable, Hashable, Identifiable {
    public let id: RouteID
    public let routeID: RouteID
    public let sourceGroupID: PlatformObjectHandle
    public let destinationGroupID: DeviceUID
    public let configuration: RouteConfiguration
    public let transport: AudioExecutionTransportDescriptor
    public let processing: ProcessingChain

    public init(
        routeID: RouteID,
        sourceGroupID: PlatformObjectHandle,
        destinationGroupID: DeviceUID,
        configuration: RouteConfiguration = RouteConfiguration(),
        transport: AudioExecutionTransportDescriptor = .standardNative,
        processing: ProcessingChain = ProcessingChain()
    ) {
        self.id = routeID
        self.routeID = routeID
        self.sourceGroupID = sourceGroupID
        self.destinationGroupID = destinationGroupID
        self.configuration = configuration
        self.transport = transport
        self.processing = processing
    }
}

/// Immutable compiled representation of what the audio runtime should execute.
public struct ExecutionPlan: Sendable, Hashable, Identifiable {
    public let id: ExecutionPlanID
    public let revision: StateRevision
    public let routes: [RouteExecutionSpec]
    public let sharedSources: [SharedSourceExecution]
    public let sharedDestinations: [SharedDestinationExecution]
    public let routeBindings: [RouteBinding]
    public let sourceBindings: [SourceBinding]
    public let destinationBindings: [DestinationBinding]
    public let routeExecutions: [RouteExecution]
    public let adapters: [ExecutionAdapter]
    public let generation: UInt64
    public let nodes: [NodeID: GraphNode]
    public let connections: [DAGConnection]
    public let executionOrder: [NodeID]
    public let safetyPolicy: OutputSafetyPolicy
    public let nodeFormats: [NodeID: AudioFormatDescriptor]
    public let edgeContracts: [UUID: AudioFormatNegotiation]

    public init(
        id: ExecutionPlanID = ExecutionPlanID(),
        revision: StateRevision = StateRevision(rawValue: 1),
        routes: [RouteExecutionSpec] = [],
        sharedSources: [SharedSourceExecution] = [],
        sharedDestinations: [SharedDestinationExecution] = [],
        routeBindings: [RouteBinding] = [],
        sourceBindings: [SourceBinding] = [],
        destinationBindings: [DestinationBinding] = [],
        routeExecutions: [RouteExecution] = [],
        adapters: [ExecutionAdapter] = [],
        generation: UInt64 = 1,
        nodes: [NodeID: GraphNode] = [:],
        connections: [DAGConnection] = [],
        executionOrder: [NodeID] = [],
        safetyPolicy: OutputSafetyPolicy = .limiter,
        nodeFormats: [NodeID: AudioFormatDescriptor] = [:],
        edgeContracts: [UUID: AudioFormatNegotiation] = [:]
    ) {
        self.id = id
        self.revision = revision
        self.routes = routes
        self.sharedSources = sharedSources
        self.sharedDestinations = sharedDestinations
        self.routeBindings = routeBindings
        self.sourceBindings = sourceBindings
        self.destinationBindings = destinationBindings
        self.routeExecutions = routeExecutions
        self.adapters = adapters
        self.generation = generation
        self.nodes = nodes
        self.connections = connections
        self.executionOrder = executionOrder
        self.safetyPolicy = safetyPolicy
        self.nodeFormats = nodeFormats
        self.edgeContracts = edgeContracts
    }
}

/// Computes the diff between two execution plans for atomic transition.
public struct ExecutionPlanDiff: Sendable {
    public let added: [RouteExecutionSpec]
    public let removed: [RouteExecutionSpec]
    public let updated: [RouteExecutionSpec]

    public let addedSharedSources: [SharedSourceExecution]
    public let removedSharedSources: [SharedSourceExecution]
    public let addedSharedDestinations: [SharedDestinationExecution]
    public let removedSharedDestinations: [SharedDestinationExecution]
    public let addedBindings: [RouteBinding]
    public let removedBindings: [RouteBinding]
    public let updatedBindings: [RouteBinding]

    public let addedRoutes: [RouteExecution]
    public let removedRoutes: [RouteID]
    public let changedRoutes: [RouteExecution]
    public let addedAdapters: [ExecutionAdapter]
    public let removedAdapters: [AdapterID]

    public init(
        added: [RouteExecutionSpec] = [],
        removed: [RouteExecutionSpec] = [],
        updated: [RouteExecutionSpec] = [],
        addedSharedSources: [SharedSourceExecution] = [],
        removedSharedSources: [SharedSourceExecution] = [],
        addedSharedDestinations: [SharedDestinationExecution] = [],
        removedSharedDestinations: [SharedDestinationExecution] = [],
        addedBindings: [RouteBinding] = [],
        removedBindings: [RouteBinding] = [],
        updatedBindings: [RouteBinding] = [],
        addedRoutes: [RouteExecution] = [],
        removedRoutes: [RouteID] = [],
        changedRoutes: [RouteExecution] = [],
        addedAdapters: [ExecutionAdapter] = [],
        removedAdapters: [AdapterID] = []
    ) {
        self.added = added
        self.removed = removed
        self.updated = updated
        self.addedSharedSources = addedSharedSources
        self.removedSharedSources = removedSharedSources
        self.addedSharedDestinations = addedSharedDestinations
        self.removedSharedDestinations = removedSharedDestinations
        self.addedBindings = addedBindings
        self.removedBindings = removedBindings
        self.updatedBindings = updatedBindings
        self.addedRoutes = addedRoutes
        self.removedRoutes = removedRoutes
        self.changedRoutes = changedRoutes
        self.addedAdapters = addedAdapters
        self.removedAdapters = removedAdapters
    }

    public static func compute(from old: ExecutionPlan?, to new: ExecutionPlan) -> ExecutionPlanDiff {
        guard let old else {
            return ExecutionPlanDiff(
                added: new.routes,
                removed: [],
                updated: [],
                addedSharedSources: new.sharedSources,
                removedSharedSources: [],
                addedSharedDestinations: new.sharedDestinations,
                removedSharedDestinations: [],
                addedBindings: new.routeBindings,
                removedBindings: [],
                updatedBindings: [],
                addedRoutes: new.routeExecutions,
                removedRoutes: [],
                changedRoutes: [],
                addedAdapters: new.adapters,
                removedAdapters: []
            )
        }

        let oldMap = Dictionary(uniqueKeysWithValues: old.routes.map { ($0.routeID, $0) })
        let newMap = Dictionary(uniqueKeysWithValues: new.routes.map { ($0.routeID, $0) })

        var added: [RouteExecutionSpec] = []
        var removed: [RouteExecutionSpec] = []
        var updated: [RouteExecutionSpec] = []

        for spec in new.routes {
            if let oldSpec = oldMap[spec.routeID] {
                if oldSpec.configuration != spec.configuration ||
                   oldSpec.processObjectID != spec.processObjectID ||
                   oldSpec.outputDevice != spec.outputDevice {
                    updated.append(spec)
                }
            } else {
                added.append(spec)
            }
        }

        for oldSpec in old.routes where newMap[oldSpec.routeID] == nil {
            removed.append(oldSpec)
        }

        // Diff shared sources
        let oldSources = Dictionary(uniqueKeysWithValues: old.sharedSources.map { ($0.processObjectID, $0) })
        let newSources = Dictionary(uniqueKeysWithValues: new.sharedSources.map { ($0.processObjectID, $0) })
        var addedSources: [SharedSourceExecution] = []
        var removedSources: [SharedSourceExecution] = []
        for src in new.sharedSources where oldSources[src.processObjectID] == nil {
            addedSources.append(src)
        }
        for src in old.sharedSources where newSources[src.processObjectID] == nil {
            removedSources.append(src)
        }

        // Diff shared destinations
        let oldDests = Dictionary(uniqueKeysWithValues: old.sharedDestinations.map { ($0.deviceUID, $0) })
        let newDests = Dictionary(uniqueKeysWithValues: new.sharedDestinations.map { ($0.deviceUID, $0) })
        var addedDests: [SharedDestinationExecution] = []
        var removedDests: [SharedDestinationExecution] = []
        for dst in new.sharedDestinations where oldDests[dst.deviceUID] == nil {
            addedDests.append(dst)
        }
        for dst in old.sharedDestinations where newDests[dst.deviceUID] == nil {
            removedDests.append(dst)
        }

        // Diff bindings
        let oldBindings = Dictionary(uniqueKeysWithValues: old.routeBindings.map { ($0.routeID, $0) })
        let newBindings = Dictionary(uniqueKeysWithValues: new.routeBindings.map { ($0.routeID, $0) })
        var addedBindings: [RouteBinding] = []
        var removedBindings: [RouteBinding] = []
        var updatedBindings: [RouteBinding] = []
        for binding in new.routeBindings {
            if let oldBinding = oldBindings[binding.routeID] {
                if oldBinding != binding {
                    updatedBindings.append(binding)
                }
            } else {
                addedBindings.append(binding)
            }
        }
        for binding in old.routeBindings where newBindings[binding.routeID] == nil {
            removedBindings.append(binding)
        }

        return ExecutionPlanDiff(
            added: added,
            removed: removed,
            updated: updated,
            addedSharedSources: addedSources,
            removedSharedSources: removedSources,
            addedSharedDestinations: addedDests,
            removedSharedDestinations: removedDests,
            addedBindings: addedBindings,
            removedBindings: removedBindings,
            updatedBindings: updatedBindings,
            addedRoutes: new.routeExecutions,
            removedRoutes: removed.map { $0.routeID },
            changedRoutes: [],
            addedAdapters: new.adapters,
            removedAdapters: []
        )
    }
}
