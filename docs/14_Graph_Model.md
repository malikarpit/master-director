# AudioRouter — Graph Model Specification

**Document ID:** DOC-14  
**Version:** 1.0  
**Status:** Approved Design Baseline  
**Parent Group:** Group 5 — Routing Model  

## 1. Purpose

This document defines the formal graph representation used by AudioRouter. It translates the routing model into a rigorous topology model suitable for the Graph View, validation, compilation, persistence, undo/redo, automation, diagnostics, and the future execution engine.

The graph is the canonical representation of **signal topology**. Mixer View is not a competing data model; it is a structured projection of the same graph.

### 1.1 Phase 2 Activated Execution Boundary & Port Model

- **Phase 2 Execution Boundary:** The audio execution runtime supports many-to-many topologies including multi-hop intermediate routing (`BusNode`, `MixerNode`, `SplitterNode`, `ProcessorNode`), format propagation, explicit edge format contracts, and deterministic sub-DAG evaluation. Direct 1:1 `SourceNode → DestinationNode` routes remain fully backward-compatible.
- **Authoritative Port Model:** Node-owned port modeling is authoritative via `GraphPort` collections on each node variant. Connections are validated against node and port compatibility, channel layouts, and directionality.

## 2. Graph Definition

AudioRouter uses a directed typed graph:

```text
G = (V, P, E, A, M)
```

where:

- `V` = nodes
- `P` = ports owned by nodes
- `E` = directed connections between compatible ports
- `A` = node/route parameters and metadata
- `M` = graph-level metadata, policies, revisions, and presentation state

The graph is not merely a visual drawing. It is a semantic representation from which the execution graph can be compiled.

## 3. Graph Layers

The system distinguishes at least three related graph forms:

```text
Logical Graph
     ↓ validation / compilation
Execution Graph
     ↓ backend realization
Runtime Audio Topology
```

### 3.1 Logical Graph

Represents user intent and conceptual signal structure.

### 3.2 Execution Graph

Represents executable nodes, adaptation stages, scheduling dependencies, and concrete processing topology.

### 3.3 Runtime Audio Topology

Represents the currently realized paths in the selected backend/device environment.

These layers must not be conflated.

## 4. Node Identity

Each node has a stable logical identity:

```text
nodeID
```

The node may additionally have:

```text
runtimeID
platformID
hardwareID
providerID
```

Only the logical ID is suitable as the primary persistent graph reference.

## 5. Node Categories

A node declares a type.

Recommended conceptual types:

```text
SOURCE
DESTINATION
BUS
MIXER
SPLITTER
MERGER
PROCESSOR
ADAPTER
MONITOR
RECORDER
NETWORK_ENDPOINT
PLUGIN
```

The type system is extensible.

## 6. Node Roles

Type and role are distinct concepts.

A node can expose capabilities such as:

```text
canProduceAudio
canConsumeAudio
canTransformAudio
canFanOut
canAggregate
canMonitor
```

This allows future nodes without creating an overly rigid inheritance hierarchy.

## 7. Port Graph

Ports are explicit graph entities.

A connection is defined as:

```text
OutputPort → InputPort
```

rather than simply:

```text
Node → Node
```

This distinction is required for multi-port and multi-channel nodes.

Example:

```text
Audio Interface
├── Input 1–2
├── Output 1–2
└── Headphone 1–2
```

## 8. Port Compatibility

Port compatibility depends on declared capabilities.

A compatibility evaluation should consider:

- Direction
- Channel counts
- Channel layouts
- Sample rates
- Sample formats
- Connection multiplicity
- Processing constraints
- Backend limitations

Compatibility outcomes:

```text
DIRECT
ADAPTABLE
PENDING
INCOMPATIBLE
UNSUPPORTED
```

## 9. Edge Model

Each edge contains at minimum:

```text
edgeID
sourcePortID
destinationPortID
state
metadata
```

Additional execution or user parameters may be referenced through a Route object.

## 10. Route vs Edge

The distinction is deliberate.

### Edge

Describes **topology**:

```text
A.out → B.in
```

### Route

Describes **user/control semantics** associated with that topology:

```text
Spotify → JBL
Gain = -3 dB
Mute = false
Origin = Manual
```

A route may reference one or more execution relationships in future implementations, particularly when one logical route requires internal adaptation nodes.

## 11. Directedness

The logical graph is directed.

Signal direction must be explicit.

Illegal topology examples:

```text
Output → Output
Input → Input
```

## 12. Cycle Policy

The user-facing graph should be acyclic by default.

A cycle such as:

```text
A → B → C → A
```

must be rejected unless a future explicit feedback construct safely defines its semantics.

The architecture may support controlled internal feedback in the future, but arbitrary user cycles are not valid.

## 13. Graph Invariants

A valid graph must satisfy at least:

1. Every edge references existing ports.
2. Every port belongs to an existing node.
3. Directions are compatible.
4. Connection multiplicity constraints are respected.
5. Required node inputs are satisfied where required.
6. Unsupported cycles are absent.
7. Node and port capability contracts are respected.
8. Resource limits are respected.
9. Parameters are within valid ranges.
10. Runtime requirements are represented separately from logical validity.
11. Phase 2 Execution Topology: Intermediate node routing (buses, splitters, mixers, chained processors) is fully supported and executed within the deterministic graph evaluator and simulated runtime. Cycles remain strictly prohibited.
12. Port Model Authority: Connections between nodes reference node-owned ports with validated channel layout descriptors and compatibility.

## 14. Graph Validation

Validation should occur before committing a graph revision.

Suggested pipeline:

```text
Edit Request
    ↓
Structural Validation
    ↓
Semantic Validation
    ↓
Capability Validation
    ↓
Resource Validation
    ↓
Execution Feasibility Validation
    ↓
Commit / Reject
```

## 15. Structural Validation

Checks include:

- Missing nodes
- Missing ports
- Duplicate IDs
- Invalid references
- Self-connections where prohibited
- Illegal directions
- Duplicate edges
- Invalid ownership

## 16. Semantic Validation

Checks include:

- Source is capable of producing audio
- Destination can receive audio
- Bus topology is meaningful
- Mixer inputs are compatible
- Processor requirements are met
- Parent/child semantics are valid

## 17. Capability Validation

Example:

```text
Stereo source
      ↓
Mono destination
```

May be:

```text
ADAPTABLE
```

if a downmix adapter exists.

## 18. Execution Feasibility Validation

A logically valid graph may still be impossible to realize on the active backend.

Example:

```text
Safari/YouTube identified
```

but:

```text
Independent audio capture unavailable
```

The graph can remain logically valid but runtime state becomes unavailable/pending.

## 19. Graph Compilation

The logical graph should compile into an execution graph.

Compilation can:

- Expand implicit mixers
- Insert adapters
- Resolve buses
- Resolve splitters
- Resolve mergers
- Insert format converters
- Insert channel mappers
- Bind backend endpoints
- Calculate processing order
- Determine resource requirements
- Calculate graph latency metadata

## 20. Compilation Ordering

The graph should be transformed into a deterministic executable ordering.

For an acyclic graph:

```text
Sources
  ↓
Pre-processing
  ↓
Buses / Mixers
  ↓
Processors
  ↓
Splits / adapters
  ↓
Destinations
```

Exact order depends on topology, not a hard-coded pipeline.

## 21. Hidden Execution Nodes

Compilation may create nodes not explicitly created by the user.

Examples:

```text
Stereo → Mono Adapter
Resampler
Channel Mapper
Mix Stage
Delay Compensation
```

These should carry metadata:

```text
origin = IMPLICIT_EXECUTION_NODE
```

They are inspectable in Advanced diagnostics and expandable graph views.

## 22. Logical Simplicity

For a simple user graph:

```text
Spotify → JBL
```

the UI should remain visually simple even if the execution engine creates internal stages.

The user should not need to understand every implementation detail.

## 23. Graph Revision

Every committed graph state receives a revision.

Example:

```text
Revision 101
Revision 102
Revision 103
```

Revisions are immutable snapshots for history purposes.

## 24. Topology Revision

A topology revision is created by changes such as:

```text
Add node
Remove node
Add edge
Remove edge
Insert processor
Remove processor
Move route endpoint
```

## 25. Parameter Revision

A parameter revision is created by changes such as:

```text
Gain
Mute
Pan
Threshold
EQ band
Delay compensation
```

The engine should be able to apply parameter-only updates without rebuilding the entire graph where safe.

## 26. Presentation State

Graph layout must be stored independently of signal topology.

Example:

```text
Node A position = (120, 100)
Node B position = (480, 100)
```

Moving a node must not alter audio behavior.

Presentation metadata may include:

- Position
- Size
- Collapse state
- Group membership
- Visual label
- Color/category token
- Comment
- View-specific visibility

## 27. Graph Groups

Groups organize nodes visually.

A group does not change signal semantics unless it is explicitly converted into or associated with a signal bus.

Groups may support:

- Collapse/expand
- Move together
- Selection
- Naming
- Color/category

## 28. Buses in the Graph

Buses are actual signal nodes.

Example:

```text
Spotify ─┐
Safari ──┼→ Music Bus
VLC ─────┘
```

The bus may then feed:

```text
Music Bus → JBL
Music Bus → AirPods
```

Nested buses are permitted where validation confirms a valid topology.

## 29. Splitter Semantics

A splitter represents fan-out.

```text
A → Splitter → B
             → C
```

The logical signal is the same upstream signal. Downstream route parameters may differ.

## 30. Merger Semantics

A merger aggregates upstream signals.

```text
A ─┐
B ─┼→ Merger → C
C ─┘
```

The execution system must perform safe summing/mixing rather than undefined signal overwriting.

## 31. Mixer Semantics

A mixer is an explicit aggregation point with per-input controls and optional master controls.

Typical parameters:

```text
Input gain
Mute
Pan
Master gain
Metering
```

## 32. Parent/Child Graph Relationships

Source hierarchy does not necessarily mean nested audio processing.

Example:

```text
Safari
  └── YouTube
```

means identity hierarchy.

If a user also creates:

```text
Safari → AirPods
YouTube → JBL
```

the routing engine resolves the more specific child behavior first.

## 33. Graph Queries

The core graph service should support queries such as:

```text
nodes()
sourceNodes()
destinationNodes()
buses()
routesForSource()
routesToDestination()
parentsOf(node)
childrenOf(node)
upstream(node)
downstream(node)
pathsBetween(A, B)
connectedComponents()
```

These queries should be deterministic and safe for concurrent control-plane use.

## 34. Path Semantics

A path is an ordered sequence of nodes/edges between source and destination.

Example:

```text
Spotify → Music Bus → EQ → JBL
```

The engine must be able to inspect the path for:

- Gain stages
- Processing nodes
- Delay
- Sample-rate adapters
- Channel transformations
- Backend boundaries

## 35. Multiple Paths

There can be multiple independent paths between two logical endpoints.

Example:

```text
Spotify → Bus A → JBL
Spotify → Bus B → JBL
```

They should remain distinguishable if both are logically valid.

## 36. Duplicate Routes

Exact duplicate logical routes should normally be rejected or normalized to one route unless the topology explicitly requires multiple independent paths.

The behavior must be deterministic.

## 37. Source-to-Source Connections

Direct source-to-source connections are not valid unless one entity explicitly acts as a processor/forwarding node.

Sources are producers by default, not sinks.

## 38. Destination-to-Destination Connections

Not valid unless the entities expose appropriate processing/input-output roles.

## 39. Virtual Nodes

Virtual nodes are first-class.

They may represent:

- Virtual output
- Virtual input
- Internal bus
- Test signal
- Recorder
- Analyzer
- Future network transport

## 40. Graph Templates

A graph can be serialized as a reusable template.

Templates may contain abstract references such as:

```text
$currentHeadphones
$currentDefaultOutput
$primaryMusicApp
```

Variable binding is a future extension but the graph model should reserve the concept.

## 41. Template Portability

An exported graph must remain readable even when:

- Device absent
- Application absent
- Browser tab absent
- Driver absent
- Plugin absent

Unavailable entities should be preserved as unresolved references rather than silently deleted.

## 42. Unsupported Nodes on Import

If a graph contains an unknown node type:

```text
UnknownNode
```

the importer should preserve it as a disabled/unresolved node where safe instead of destroying the graph.

## 43. Undo/Redo

Graph edits should be reversible.

Undo must cover at minimum:

- Add/remove node
- Connect/disconnect route
- Parameter changes
- Grouping
- Bus creation
- Processor insertion/removal
- Layout changes in Graph View where practical

Topology and parameter changes may have different internal command categories but should participate in one user-visible history.

## 44. Atomic Graph Transactions

Multiple related edits should be committed atomically where possible.

Example:

```text
Remove Spotify → JBL
Add Spotify → AirPods
```

should appear as one coherent user operation rather than two half-applied graph states.

## 45. Last Known Good Graph

The system should retain a valid prior execution state.

If compilation of a new graph fails:

```text
Requested Graph 204
      ↓ compile failed
Keep Graph 203 active
```

The user should receive an explanation while audio remains stable.

## 46. Graph Health

A graph may be:

```text
VALID
VALID_WITH_WARNINGS
PENDING_RUNTIME
DEGRADED
INVALID
UNAVAILABLE
```

Graph health should aggregate node, route, backend, and capability states.

## 47. Resource Limits

The system may impose technical limits on:

- Nodes
- Routes
- Processing stages
- Buses
- Simultaneous active paths
- CPU load
- Memory

Limits should be high enough not to artificially constrain normal use and must fail gracefully.

## 48. Graph Security

Graph definitions and imported data must not be able to invoke arbitrary system behavior merely by being loaded.

Any future programmable node/plugin must operate through controlled interfaces.

## 49. Graph and Mixer Synchronization

Mixer View must derive its state from the canonical graph/state store.

Example:

```text
Graph:
Spotify → JBL

Mixer:
Spotify
Output: JBL
```

An edit in either view commits one canonical change.

## 50. Graph and Automation Synchronization

Automation evaluates against graph state rather than maintaining an independent topology.

An automation action creates a command affecting the canonical graph.

## 51. Graph and Persistence Synchronization

Persistence stores committed logical state, not arbitrary UI mutations.

Writes should occur after state commit and use schema/version information.

## 52. Graph Diagnostics

The graph engine should be able to explain:

- Why a connection is invalid
- Why a route is pending
- Why an adapter was inserted
- Why a backend was selected
- Why a route was overridden
- Why an endpoint is unavailable

## 53. Graph Serialization Concept

A conceptual serialized graph may resemble:

```text
Graph
├── schemaVersion
├── graphID
├── topologyRevision
├── parameterRevision
├── nodes[]
├── ports[]
├── edges[]
├── routes[]
├── policies[]
├── groups[]
└── presentation
```

The actual storage encoding is specified later.

## 54. Graph Evolution

The model should permit new node types and capabilities without changing old graph meanings.

Schema versioning and migration are mandatory.

## 55. Design Principle

The Graph Model must be:

- Deterministic
- Extensible
- Serializable
- Inspectable
- Validatable
- Executable
- UI-independent
- Driver-independent

The same graph must remain conceptually meaningful whether the active backend is native Core Audio, AudioRouter's future driver, a test backend, or a mixture of supported mechanisms.
