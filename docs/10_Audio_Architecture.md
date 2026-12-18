# AudioRouter — Audio Architecture Specification

**Document ID:** AR-AUD-010  
**Version:** 1.0  
**Status:** Design Baseline  
**Audience:** Architecture, audio-engine, platform, driver, QA, and performance engineering teams

---

## 1. Purpose

This document defines the technical audio architecture of AudioRouter. It establishes the abstractions and engineering rules that govern how audio enters the system, is represented internally, is transformed through a routing graph, is mixed and processed, and is delivered to one or more physical or virtual destinations.

The architecture is intentionally more capable than the minimum requirements of the first release. The first implementation should remain conservative in what it executes, but the underlying contracts must allow the product to grow toward professional-grade routing, mixing, synchronization, DSP, analysis, and future plugin capabilities.

The architecture is also explicitly **native-first**. AudioRouter should use macOS/Core Audio facilities whenever they provide the required capability with acceptable correctness, latency, reliability, and operational cost. A proprietary virtual audio driver is an implementation option, not an assumption or a dependency of the conceptual audio model.

---

## 2. Governing Principles

### 2.1 Capability floor

AudioRouter should support at least the audio formats, sample rates, channel layouts, transport characteristics, and other relevant capabilities exposed by supported hardware and the macOS audio stack whenever technically feasible.

The application must not impose an arbitrary lower capability ceiling merely because a simpler implementation is convenient.

Where a device supports 192 kHz and the active topology can safely operate at 192 kHz, the engine should be able to negotiate that configuration. Where a device supports a non-stereo channel layout, the architecture must not assume that all audio is permanently two-channel.

### 2.2 Canonical internal representation

Device-specific representations must be adapted at boundaries. The internal graph should operate on an explicit canonical representation with controlled conversion boundaries.

This prevents individual devices from leaking assumptions into the routing engine and allows the same logical graph to run across different hardware configurations.

### 2.3 Real-time safety over convenience

The real-time audio path is a special execution environment. Operations that can block, allocate unpredictably, perform file I/O, perform network I/O, or wait for non-real-time subsystems must be excluded from the real-time critical path.

### 2.4 Active-path processing

Only processing required by the active topology should consume real-time resources. Disconnected, bypassed, muted, dormant, or otherwise unnecessary branches should not be processed at full cost merely because their nodes remain represented in configuration.

### 2.5 Event-driven control plane

The control plane should prefer events, callbacks, notifications, and explicit state transitions over high-frequency polling. Polling is a fallback for capabilities that genuinely lack suitable event mechanisms and must be adaptive and bounded.

### 2.6 Continuous operation when necessary

AudioRouter should not require the main UI window to remain open to maintain configured behavior. If a route, virtual endpoint, automation rule, or other feature requires a persistent background/audio service, the service should continue running while minimizing resource usage.

### 2.7 Correctness before optimization

Resource efficiency must never be achieved by introducing avoidable audio glitches, unsafe synchronization, corrupted state, or undefined timing behavior.

### 2.8 Graph is authoritative

The user-facing routing graph is a logical graph, but the audio engine executes a validated, compiled representation derived from it. The logical graph remains the canonical intent; execution structures are replaceable artifacts.

### 2.9 Fail locally when safe

Failure of one route, endpoint, processor, or optional capability should not unnecessarily terminate unrelated working audio paths.

### 2.10 Explicit capability detection

The engine must discover capabilities rather than hard-code assumptions. A device or backend may report support for sample formats, rates, channel layouts, clock properties, process taps, virtual endpoints, synchronization, or other features.

---

## 3. Conceptual Audio Pipeline

The engine is modeled as a layered pipeline:

```text
Audio Source Discovery
        ↓
Source Acquisition / Capture
        ↓
Input Normalization
        ↓
Logical Routing Graph
        ↓
Graph Validation
        ↓
Execution Graph Compilation
        ↓
Real-Time Graph Execution
        ↓
Mixing / Gain / DSP / Mapping
        ↓
Per-Output Adaptation
        ↓
Device / Backend Interface
        ↓
Physical or Virtual Audio Device
```

Not every route will necessarily use every stage. A simple native path may bypass expensive processing entirely:

```text
Source → Route → Output
```

A richer path may become:

```text
Source
  ↓
Input Gain
  ↓
Bus
  ↓
Mixer
  ↓
EQ
  ↓
Channel Mapper
  ↓
Limiter
  ↓
Bluetooth Output
```

The execution engine must be able to specialize the processing graph so that unused stages incur no meaningful runtime cost.

---

## 4. Audio Domains

AudioRouter should distinguish several domains rather than treating all audio data as equivalent.

### 4.1 Source domain

A source is an identified origin of audio. It may represent an application, a sub-session, a browser tab/media entity, a virtual source, or another routable producer supported by the platform.

Source identity and audio transport are related but distinct.

For example:

```text
Identity:
Safari → YouTube

Transport:
Audio stream associated with Safari process/session
```

The system must never claim independent routing merely because it knows the identity of a tab or web service.

### 4.2 Logical graph domain

The logical graph describes user intent:

```text
Source → Bus → Processor → Output
```

It is independent from hardware format, buffer size, and runtime pointer addresses.

### 4.3 Execution domain

The execution graph describes the actual sequence of operations required to produce buffers for active outputs.

It may contain specialized nodes, cached state, precomputed routing matrices, conversion stages, and device-specific adapters.

### 4.4 Device domain

Each physical or virtual audio endpoint has its own capabilities and timing characteristics. Device adapters isolate these characteristics from the graph core.

---

## 5. Internal Audio Format

### 5.1 Primary representation

The preferred real-time internal sample representation is **32-bit floating point**.

Reasons:

- efficient modern CPU representation;
- substantial numerical headroom compared with fixed-point integer audio;
- native suitability for gain, mixing, DSP, and interpolation;
- reduced conversion overhead relative to a mixed internal-format design;
- compatibility with common Core Audio processing conventions.

The use of Float64 should remain an architectural option for specialized offline or non-real-time processing, but it should not be assumed for the real-time graph.

### 5.2 Normalized sample domain

The engine should represent samples in a consistent floating-point domain and make gain semantics explicit. No UI percentage should be used as the actual engine representation of gain.

The engine should be capable of representing values beyond nominal full-scale internally when safe to do so. Final output stages are responsible for preventing invalid or undesirable physical output conditions.

### 5.3 Interleaving

The engine should support both interleaved and non-interleaved device representations at the backend boundary. The preferred internal representation should be selected based on the processing architecture and performance characteristics, with non-interleaved planar buffers considered a strong default for modular DSP.

### 5.4 Channel count

No architectural component should assume stereo as the universal format.

Stereo should remain the default consumer-facing case, but the engine must represent channel count explicitly and be capable of supporting mono, stereo, and higher channel-count endpoints when exposed by the underlying platform and hardware.

---

## 6. Channel Layout Model

A channel is not merely an array index. When channel semantics are known, they must be represented explicitly.

Examples include:

```text
Left
Right
Center
LFE
Left Surround
Right Surround
Left Rear
Right Rear
```

The engine should support a channel-layout descriptor that can express:

- channel count;
- semantic labels where known;
- channel order;
- source-to-destination mapping;
- whether a mapping is lossless, downmixing, or upmixing.

This is necessary for future multi-channel and pro-audio support.

---

## 7. Sample-Rate Architecture

### 7.1 Device rates

A physical device owns or participates in a hardware sample-rate domain. The device adapter is responsible for discovering supported rates and the current operating rate.

### 7.2 Engine processing rate

AudioRouter may establish an internal processing sample rate where necessary. That rate must not be chosen arbitrarily when the topology requires a different choice.

The engine should prefer a topology-wide rate that minimizes unnecessary conversion while preserving correctness and capability.

### 7.3 Rate negotiation

Rate negotiation should consider:

1. source constraints;
2. active output constraints;
3. backend capabilities;
4. DSP node requirements;
5. synchronization requirements;
6. resource cost;
7. user preference where applicable.

### 7.4 Rate changes

A rate change is a topology-affecting event and should normally result in a validated execution-graph reconfiguration rather than ad-hoc mutation of live processing state.

The system should attempt to preserve audio continuity where technically safe, but correctness takes priority when hardware requires a discontinuity.

---

## 8. Sample-Rate Conversion

AudioRouter must treat sample-rate conversion as a first-class boundary operation rather than a hidden side effect.

A conversion stage should define:

- input rate;
- output rate;
- quality policy;
- latency contribution;
- channel behavior;
- CPU cost;
- reset/reinitialization requirements.

Quality policies should eventually include at least:

```text
Efficiency
Balanced
High Quality
```

The initial implementation should use trusted, well-tested conversion facilities rather than implementing a novel resampler prematurely.

---

## 9. Buffer Architecture

### 9.1 Buffer ownership

Every real-time buffer must have clearly defined ownership and lifetime semantics.

### 9.2 Buffer size

Buffer sizes are constrained by backends and devices. AudioRouter should not assume a single universally optimal buffer size.

The engine should support adaptive operation around supported device constraints and expose a bounded configuration surface for advanced users.

### 9.3 Buffering modes

Conceptually:

```text
LOW LATENCY
BALANCED
HIGH STABILITY
```

These modes should translate to measurable engine policies rather than marketing labels.

### 9.4 No unbounded buffering

No queue in the real-time pipeline may grow without bound. Backpressure and drop/recovery policies must be explicitly defined.

For normal local audio playback, dropping audio is generally undesirable; therefore the preferred response to overload is to preserve deterministic behavior and report an error condition rather than silently accumulating infinite latency.

---

## 10. Clock Domains

Multiple devices may use independent hardware clocks. This is especially important when routing one source to several physical outputs simultaneously.

AudioRouter therefore requires a clock-domain abstraction.

### 10.1 Master clock

The engine should maintain a logical master timing reference for synchronization decisions.

The master may be derived from:

- a selected device;
- a backend timing source;
- a stable system clock;
- a virtual clock in a controlled backend.

### 10.2 Drift

Independent devices can drift relative to one another. The engine should not assume that two nominally 48 kHz devices produce exactly the same number of frames over time.

### 10.3 Drift handling

Possible strategies include:

- controlled asynchronous sample-rate conversion;
- bounded resampling adjustment;
- output-specific clock compensation;
- topology restrictions where synchronization cannot be achieved safely.

### 10.4 Synchronization policy

The system should support a policy concept such as:

```text
Minimize Latency
Balanced
Maximize Synchronization
```

The policy may change buffering and compensation behavior without changing logical routing intent.

---

## 11. Latency Model

Latency is path-specific, not merely a device property.

A route may include:

```text
Capture latency
+ source buffering
+ graph buffering
+ DSP latency
+ resampler latency
+ synchronization compensation
+ device output latency
```

The engine should therefore represent an estimated or measured end-to-end latency for active paths whenever data is available.

Example:

```text
Spotify → AirPods
Estimated path latency: 74 ms

Spotify → JBL
Estimated path latency: 48 ms
```

These values are diagnostic information and must not be presented as exact unless the measurement method supports that claim.

---

## 12. Native-First Backend Boundary

The audio engine should not directly depend on a single implementation mechanism.

Conceptually:

```text
Audio Backend Interface
        ├── Native Core Audio Backend
        ├── Custom Virtual Driver Backend
        └── Test / Simulation Backend
```

Backends expose capabilities rather than forcing the engine to know their implementation details.

A capability may look conceptually like:

```text
CanCaptureProcessAudio
CanCreateVirtualEndpoint
CanRoutePerProcess
CanExposeIndependentStreams
SupportsMultiOutputSynchronization
SupportsFormatNegotiation
```

The actual API should be defined in the implementation architecture documents.

---

## 13. Real-Time Threading Rules

The real-time processing path must obey strict rules.

### Prohibited or strongly discouraged in RT code

- blocking mutexes;
- waiting on semaphores;
- file access;
- network access;
- Objective-C message patterns that are not proven safe for the path;
- dynamic memory allocation;
- uncontrolled logging;
- synchronous IPC;
- UI callbacks;
- expensive graph traversal;
- unpredictable system calls.

### Preferred behavior

- preallocated buffers;
- lock-free or wait-free handoff where practical;
- immutable execution graphs;
- precomputed routing matrices;
- bounded algorithms;
- predictable memory access;
- simple hot-path operations.

The project should maintain a written real-time coding standard and reject code review changes that violate it without an explicit, measured justification.

---

## 14. Graph-to-Audio Boundary

The logical routing graph is not executed directly by traversing arbitrary objects during every audio callback.

Instead:

```text
Logical Graph
     ↓
Validate
     ↓
Normalize
     ↓
Compile
     ↓
Schedule
     ↓
Execution Graph
```

The execution graph should contain everything necessary for predictable processing.

Examples of precomputed state:

- topological ordering;
- active branches;
- node adjacency;
- channel maps;
- route gains;
- mixer fan-in plans;
- required format conversions;
- latency compensation;
- bypass decisions;
- buffer allocation plan.

---

## 15. Graph Versioning

Every compiled graph should have a monotonically identifiable version or generation.

Example:

```text
Logical Graph Revision: 417
Execution Graph Revision: 417
```

A new graph should be built and validated away from the active real-time graph.

Only after successful compilation should the new execution graph become eligible for activation.

This allows:

- atomic route updates;
- deterministic rollback;
- debugging;
- correlation with UI events;
- crash diagnostics;
- reproducible test failures.

---

## 16. Active-Path Optimization

The execution compiler should identify unreachable, silent, bypassed, and inactive portions of the logical graph.

Possible optimization states include:

```text
ACTIVE
BYPASSED
MUTED
DORMANT
UNAVAILABLE
ERROR
```

An inactive branch should not continue expensive DSP unnecessarily.

For example:

```text
Spotify
 ├──→ AirPods   ACTIVE
 └──→ JBL        UNAVAILABLE
```

The JBL branch should not consume output-processing resources if it cannot currently produce audio.

---

## 17. Resource Lifecycle

AudioRouter must distinguish the control plane from the audio plane.

### UI active

The UI may enable:

- high-resolution metering;
- graph rendering;
- animations;
- detailed device statistics;
- interactive diagnostics.

### Background active

The UI can disappear while:

- routing continues;
- automation remains active;
- required device monitoring remains active;
- virtual endpoints remain available.

### Event-waiting

When only future events matter, the control plane should block or sleep on supported event mechanisms rather than continuously polling.

### Dormant

If no persistent AudioRouter-specific functionality is required, optional workers should terminate or sleep and the process should approach the minimum practical footprint.

### Important boundary

If active routing genuinely requires a continuously running audio engine, the system must keep the required engine alive. Resource optimization never means pretending continuous work can be eliminated when it cannot.

---

## 18. Metering Architecture

Meters must not dictate the architecture of the audio path.

A meter may consume observations produced by the engine rather than forcing the engine to execute UI-specific calculations at UI frame rate.

Possible meter types:

- peak;
- RMS;
- LUFS-style integrated/short-term measurements where appropriate;
- true peak in advanced implementations.

Metering frequency should adapt to visibility and purpose.

When the UI is closed and no automation/diagnostic feature requires detailed meter data, high-rate meter calculations should be reduced or disabled.

---

## 19. Diagnostics

The audio engine should expose structured diagnostics for:

- active backend;
- sample rate;
- buffer size;
- channel count;
- estimated latency;
- clock state;
- underruns/overruns;
- graph revision;
- processing deadline misses;
- CPU load;
- active DSP stages;
- unavailable endpoints;
- conversion stages.

Diagnostics are not allowed to become a real-time logging bottleneck. Diagnostic information should be communicated through bounded, non-blocking mechanisms.

---

## 20. Degradation Strategy

AudioRouter should degrade functionality in layers rather than fail the whole audio system.

Example:

```text
Advanced EQ unavailable
        ↓
Bypass EQ
        ↓
Continue routing
```

Another example:

```text
JBL disconnected
        ↓
Mark JBL route unavailable
        ↓
Keep AirPods route active
        ↓
Apply configured fallback if eligible
```

A degraded graph should remain visibly distinguishable from a fully healthy graph.

---

## 21. Hardware Capability Principle

The hardware capability is the **minimum supported envelope**, not the target ceiling.

The architecture must support future devices that provide:

- higher or unusual sample rates;
- additional channels;
- different interleaving modes;
- new Core Audio endpoint behaviors;
- new transport types;
- virtual endpoints;
- specialized timing behavior.

The engine must therefore negotiate, not hard-code.

---

## 22. Security and Isolation Considerations

Audio data should remain local by default.

The audio engine should not require network communication for ordinary operation.

If a future feature transmits audio, that feature must be an explicit source/destination node with its own security and permission model rather than an invisible property of the base engine.

Any privileged driver installation or system component should remain outside ordinary UI operation as much as macOS permits.

---

## 23. Reference Execution Example

Consider:

```text
Safari / YouTube
        ↓
Input Capture
        ↓
Gain = -3 dB
        ↓
Media Bus
        ├────────────→ AirPods
        │
        └→ Channel Mapper → JBL
```

The engine should ideally compile that into something conceptually like:

```text
Source Adapter
      ↓
Gain Node
      ↓
Media Bus Mixer
      ↓
Splitter
   ┌──┴───────────────┐
   ↓                  ↓
AirPods Adapter    Channel Mapper
                       ↓
                    JBL Adapter
```

Each branch then applies only the required adaptation.

---

## 24. Acceptance Criteria

The audio architecture is considered conformant when the implementation demonstrates that:

1. Internal audio processing does not rely on device-specific sample representations.
2. Mono/stereo/multi-channel support is represented explicitly.
3. Sample-rate negotiation is capability-driven.
4. Format conversion occurs at explicit boundaries.
5. Logical routing changes do not require arbitrary mutable graph traversal in the RT callback.
6. The active execution graph can be atomically replaced after validation.
7. Unrelated routes can continue operating when one branch fails, where safe.
8. The control plane can become dormant when no work requires continuous activity.
9. The UI can close while required routing continues.
10. Hardware capability is not artificially capped by the application architecture.
11. Real-time code follows explicit allocation/blocking/logging rules.
12. A test backend can exercise the graph without requiring real hardware.
13. Native Core Audio and a future custom driver can fit behind a backend abstraction.
14. Diagnostic data does not require synchronous UI interaction from the RT thread.

---

## 25. Open Technical Questions

The following should remain experimentally verified rather than assumed:

- exactly which forms of per-process audio tapping can be used on supported macOS releases;
- what degree of independent per-tab Safari audio capture/routing is technically attainable;
- which routing operations can be achieved entirely with native Core Audio facilities;
- what functionality genuinely requires a custom virtual driver or driver extension;
- the minimum practical background resource footprint;
- measurable latency and synchronization behavior across common Bluetooth devices;
- which Core Audio timing APIs provide sufficiently stable multi-device synchronization for the intended product behavior.

These questions are implementation research items, not gaps in the product model.
