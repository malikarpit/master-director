# AudioRouter — System Architecture

## 1. Purpose
This document defines the authoritative high-level architecture of AudioRouter, a native macOS real-time audio routing and mixing platform. It translates the approved product and requirements decisions into stable system boundaries without prematurely committing the project to a custom driver.

## 2. Architectural Principles
1. Simple on the surface, powerful underneath.
2. The routing graph is the canonical representation of audio intent.
3. UI is a projection of authoritative state, never the owner of audio state.
4. Native macOS/Core Audio is preferred whenever it provides equivalent capability.
5. A custom virtual audio driver is introduced only when necessary or materially superior.
6. Real-time audio processing is isolated from non-real-time UI, persistence, logging, and network activity.
7. Audio execution is derived from, but distinct from, the user-facing graph model.
8. Commands modify state; events describe state/system changes.
9. Topology changes are validated and committed atomically.
10. Components should have explicit interfaces and replaceable implementations.
11. Failure should be observable, recoverable, and safe rather than silent.
12. Platform-specific mechanisms stay behind platform boundaries.

## 3. Runtime Topology

```text
+-----------------------------+
|       AudioRouter App       |
| SwiftUI + selective AppKit  |
+-------------+---------------+
              |
          XPC / IPC
              |
+-------------v---------------+
|        AudioRouter Core     |
|                             |
| Command Coordinator         |
| Canonical State Store       |
| Routing Graph Manager       |
| Rule/Profile Managers       |
| Discovery Coordination      |
| Diagnostics                 |
+-------------+---------------+
              |
        Execution boundary
              |
+-------------v---------------+
|      Audio Execution        |
|                             |
| Graph Compiler              |
| Real-Time Engine            |
| Backend Adapter             |
+-------------+---------------+
              |
       +------+------+
       |             |
       v             v
 Core Audio      Optional custom
 native path       virtual driver
       |             |
       +------+------+
              v
      Physical / Virtual
           devices
```

The exact process decomposition is an implementation decision within these conceptual boundaries. The architecture permits the Audio Core and execution engine to begin in fewer processes and become more isolated as reliability or driver requirements justify it.

## 4. Major Components

### 4.1 Application/UI Layer
Owns:
- SwiftUI presentation.
- Selective AppKit integration for menu-bar, lifecycle, windows, and APIs not sufficiently exposed by SwiftUI.
- User interaction and accessibility.
- Rendering Mixer, Graph, Devices, Sources, Profiles, Settings, Diagnostics.
- Dispatching commands.
- Rendering events and state projections.

Must not own:
- authoritative routing state;
- real-time audio buffers;
- direct driver policy;
- blocking calls on UI rendering paths.

### 4.2 Command Coordinator
Accepts user/system commands and serializes state mutations. Examples include CreateRoute, RemoveRoute, SetRouteGain, ActivateProfile, CreateBus, ConnectNode, DisconnectNode, and ApplyAutomationAction.

Responsibilities:
- command validation;
- authorization of state transitions;
- deterministic ordering;
- priority handling for critical device/system events;
- producing command results;
- producing state/domain events;
- initiating transactional graph changes.

### 4.3 Canonical State Store
Holds authoritative logical state:
- source registry;
- destination registry;
- node registry;
- route registry;
- bus definitions;
- graph topology;
- route/mixer settings;
- profiles;
- automation rules;
- persistent configuration metadata;
- graph revision/version;
- runtime availability states.

The state store is logical, not an audio database. It should remain usable in tests without physical audio devices.

### 4.4 Routing Graph Manager
Maintains graph topology and validates graph edits. It operates on the user-facing model and produces validated graph revisions for compilation.

### 4.5 Graph Compiler
Transforms the logical routing graph into an execution graph optimized for the selected backend.

It may:
- collapse unnecessary nodes;
- insert mixers/splitters where required;
- insert format conversion/resampling;
- insert safety/limiting stages;
- resolve channel maps;
- establish processing order;
- reject unsupported topologies.

The compiled execution graph is immutable while an audio buffer is processed.

### 4.6 Real-Time Engine
Consumes audio buffers and performs real-time graph execution.

Hard constraints:
- no unbounded allocation;
- no file/database/network I/O;
- no operations that can block unpredictably;
- no UI interaction;
- no non-deterministic graph mutation.

### 4.7 Backend Layer
Provides a capability-driven abstraction for audio transport and endpoint control.

Conceptual implementations:
- NativeCoreAudioBackend;
- CustomDriverBackend;
- Test/SimulatedBackend;
- future compatible backend implementations.

Backend selection is based on capability and policy rather than product semantics.

### 4.8 Discovery Layer
Separates identity discovery from audio routing.

Subcomponents may include:
- ApplicationDiscovery;
- AudioSourceDiscovery;
- DeviceDiscovery;
- SafariIntegration;
- future browser integrations.

A discovered identity is not automatically assumed to be independently routable.

### 4.9 Persistence Layer
Stores profiles, routing state, graph layouts, automation rules, settings, and schema versions. Persistence operations never execute on the real-time audio thread.

### 4.10 Diagnostics Layer
Collects structured logs, health state, metrics, graph revisions, backend status, route state, errors, and recovery history.

## 5. Architectural State Model

The central state flow is:

```text
User / System Event
        |
        v
      Command
        |
        v
Command Coordinator
        |
        v
Canonical State Store
        |
        +----> Domain/Event Stream ----> UI
        |
        v
Validated Graph Revision
        |
        v
Graph Compiler
        |
        v
Execution Graph
        |
        v
Real-Time Engine
        |
        v
Audio Backend
```

## 6. Graph Revisioning
Every accepted topology/configuration mutation creates a monotonically identifiable graph revision.

Properties:
- immutable after publication;
- traceable in diagnostics;
- associated with command and operation IDs;
- capable of rollback to last-known-good state;
- compiled independently before activation.

## 7. Transactional Route Changes
A multi-step change should be represented as one logical transaction when the user perceives it as one operation.

Example:

```text
Move Spotify from JBL to AirPods

Validate new route
Validate destination
Compile new execution graph
Prepare backend
Commit revision
Atomically activate
Emit RouteChanged
```

The system should avoid exposing intermediate half-configured states.

## 8. Failure Isolation
A failure in a presentation layer must not inherently terminate the real-time engine. A Core service failure should trigger recovery/reconciliation. A driver failure should be detectable and should not corrupt canonical logical state.

## 9. Security Boundary
Least privilege is preferred. UI, core, and driver components should have only the privileges required for their role. Driver installation/configuration can require a separate privileged operation while normal routing should not require elevated privilege unless unavoidable.

## 10. Extensibility
The architecture supports future node types without rewriting the graph model. A generic node capability contract should allow future buses, mixers, splitters, mergers, DSP, analyzers, recorders, network endpoints, and plugins.

## 11. Architectural Non-Goals
At this stage the architecture does not assume:
- a custom driver is mandatory;
- third-party plugin ecosystem is mandatory;
- cloud services are required;
- AudioRouter is a complete music-production DAW;
- arbitrary user scripts have unrestricted system access.

## 12. Acceptance Criteria
The architecture is considered valid when:
- Mixer and Graph can operate on the same canonical graph;
- routing changes can be represented without UI-specific state;
- the audio engine can compile and execute graphs independently of UI;
- a test backend can exercise routing without physical hardware;
- backend selection can vary without changing graph semantics;
- a future driver can be added behind a defined interface;
- device/source discovery remains separable from routing;
- diagnostics can correlate UI command, graph revision, backend action, and resulting state.
