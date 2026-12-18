# AudioRouter — Testing Strategy

## 1. Purpose

This document defines the verification strategy for AudioRouter across the logical routing model, real-time audio engine, macOS integration, application and device discovery, Safari integration, persistence, automation, UI, backend selection, and optional custom AudioDriverKit-based infrastructure.

The quality bar is production-oriented. Audio correctness, real-time safety, deterministic state transitions, recoverability, privacy, and resource efficiency are release-critical properties. Visual polish is important but must not outrank audio correctness or system stability.

## 2. Quality Principles

1. Test the contract, not the implementation detail.
2. Prefer deterministic tests over subjective listening tests wherever mathematical verification is possible.
3. Keep the logical graph testable without physical hardware.
4. Validate the real-time path independently from the control plane.
5. Exercise supported Apple Silicon hardware and supported macOS releases rather than assuming portability.
6. Treat native Core Audio behavior as empirical: uncertain platform behavior is answered by focused experiments.
7. Test desired state and actual state separately.
8. Test recovery as a first-class behavior, not a rare edge case.
9. Test low-resource lifecycle states independently from active-routing states.
10. Every critical defect gets a regression test.

## 3. Verification Layers

AudioRouter uses the following layered test model:

- Unit tests: pure deterministic logic; graph validation; policies; serialization; numerical DSP primitives.
- Component tests: routing core, compiler, backend manager, discovery registries, profile/rule engines.
- Integration tests: Core Audio adapters, XPC boundaries, persistence, Safari bridge, driver interface.
- System tests: complete user flows on macOS.
- Hardware tests: actual speakers, Bluetooth devices, USB audio, HDMI/display audio, virtual endpoints.
- Performance tests: CPU, memory, wakeups, deadlines, latency, compile time, startup/recovery.
- Endurance tests: hours-long active routing and repeated state changes.
- Fault-injection tests: disconnects, crashes, malformed messages, corrupted configuration, denied permissions.
- Fuzz/property tests: graph topology, serialized state, command/event sequences, rules.

## 4. Test Environments

Primary target:
- Apple Silicon Mac.
- Supported current macOS release and the two previous major releases where supported APIs remain valid.
- Debug, release, and instrumented performance builds.

Representative device matrix:
- Internal Mac speakers.
- Apple wireless earbuds/headphones.
- Generic Bluetooth speaker.
- USB stereo interface.
- HDMI/display audio.
- Multi-channel audio interface where available.
- AudioRouter virtual endpoint once implemented.
- Existing third-party virtual audio endpoint for coexistence tests.

Browser matrix where supported:
- Safari with AudioRouter Safari Web Extension.
- Chromium-family browser integration when implemented.
- Firefox integration only after implementation reaches that milestone.

## 5. Requirement Traceability

Every requirement receives a stable ID. Examples:
- FR-DISC-001: discover audio-producing applications.
- FR-ROUTE-001: support one-to-many routing.
- FR-GRAPH-001: graph validation rejects illegal cycles.
- FR-SAFARI-001: display Safari child-source identity when available.
- NFR-RT-001: real-time path must avoid blocking operations.
- NFR-RES-001: background operation shall avoid unnecessary UI work.
- DRV-001: driver control interface is versioned.

Critical requirements map to automated tests. Requirements that depend on unavailable external hardware map to documented hardware-validation procedures and evidence.

## 6. Unit Testing

### 6.1 Routing Model

Test:
- source identity equality;
- output identity equality;
- route creation;
- route deletion;
- route lifecycle transitions;
- desired versus actual state;
- topology revision behavior;
- parameter revision behavior;
- persistence round trips;
- stable IDs;
- orphan detection;
- invalid endpoint references;
- duplicate route detection;
- route provenance.

### 6.2 Graph Validation

Test positive topologies:
- source → destination;
- source → bus → destination;
- one source → multiple outputs;
- multiple sources → one mixer → output;
- source → splitter → multiple branches;
- bus nesting where allowed;
- processor chains;
- virtual endpoints.

Test negative topologies:
- output → output;
- input-only port → input-only port;
- forbidden cycles;
- incompatible channel topology;
- unsupported format;
- missing mandatory endpoint;
- invalid graph reference;
- recursive profile/rule graph changes;
- disconnected required processing node;
- unsafe gain path.

### 6.3 Command and Event System

Test:
- deterministic command serialization;
- duplicate commands;
- stale revision rejection;
- event ordering;
- idempotency;
- conflict resolution;
- transaction rollback;
- retry semantics;
- priority handling;
- no-op commands;
- concurrent intent arbitration.

## 7. Numerical Audio Testing

The audio engine must use generated reference signals and compare output mathematically.

Reference signals:
- digital silence;
- impulse;
- single-frequency sine waves;
- swept sine;
- white/pink noise where useful;
- stereo polarity test;
- multi-channel identification signal;
- deterministic pseudo-random sequences.

For every test, document:
- sample rate;
- channels;
- frame count;
- input amplitude;
- expected processing;
- tolerance;
- measured output.

Never use exact sample equality when floating-point processing makes it inappropriate. Use documented tolerances and report maximum absolute error, RMS error, and relevant spectral/phase measurements.

## 8. Mixing Tests

Verify:
- one source at unity gain;
- two identical sources with known gains;
- multiple sources summing into a destination;
- source master gain interacting with route gain;
- mute behavior;
- pan/balance behavior;
- headroom;
- limiter behavior;
- clipping detection;
- silence preservation;
- channel-specific gain.

Example invariant:

`output = source_signal × source_gain × route_gain`, subject to defined mixing and DSP stages.

## 9. Channel Mapping Tests

Test:
- mono → stereo;
- stereo → mono;
- stereo → stereo identity mapping;
- arbitrary remapping;
- channel duplication;
- channel drop;
- unsupported layout rejection;
- channel label preservation where available.

Verify that an invalid mapping cannot reach an executable graph.

## 10. Resampling Tests

Test combinations of supported rates across realistic boundaries, including 44.1 ↔ 48 kHz and higher-rate devices where available.

Measure:
- output rate correctness;
- duration preservation;
- aliasing behavior within the selected quality class;
- phase/latency contract;
- CPU cost;
- behavior on short buffers;
- behavior during repeated rate changes.

Reference the actual resampler implementation in tests; do not assume that all device drivers behave identically.

## 11. Real-Time Safety Tests

The real-time callback path is subject to strict review and targeted instrumentation.

Forbidden or strongly discouraged operations include:
- heap allocation;
- blocking mutex acquisition;
- file I/O;
- network I/O;
- arbitrary logging;
- slow Objective-C/Swift runtime work;
- unbounded container growth;
- synchronous XPC or IPC;
- waiting for device state;
- graph compilation.

Testing techniques:
- debug allocation instrumentation;
- thread sanitizer for non-RT components, with documented limitations for audio callbacks;
- thread-affinity assertions;
- lock instrumentation;
- deadline accounting;
- repeated callback stress;
- static code review of RT entry points.

## 12. Graph Compilation Tests

The compiler must be deterministic.

Given the same logical graph and capability environment, compilation should produce semantically equivalent execution plans.

Test:
- topology ordering;
- implicit mixer insertion;
- splitter insertion;
- channel adapters;
- resampler placement;
- clock-domain boundaries;
- bypass elimination;
- inactive branch elimination;
- processor scheduling;
- backend boundary placement.

Compilation failures must not replace the last known-good executable graph.

## 13. Backend Selection Tests

Test capability-based selection using synthetic backend descriptions.

Examples:
- native supports all required capabilities → select native;
- native missing a mandatory capability → select driver if available;
- both support behavior but native has lower complexity → native;
- driver offers materially better quality/latency → selection policy may choose driver;
- selected backend becomes unavailable → safe fallback;
- no backend satisfies capability contract → route remains unresolved and explainable.

Each selection should expose a machine-readable reason code.

## 14. Discovery Tests

Verify application and device lifecycle:
- launch;
- quit;
- audio begins;
- audio stops;
- device appears;
- device disappears;
- device reconnects;
- renamed device retains stable identity where possible;
- duplicate display names remain distinguishable;
- stale process IDs do not accidentally inherit identity.

Discovery tests must validate event-driven handling first and fallback polling only where needed.

## 15. Safari Tests

Test:
- extension installed;
- extension unavailable;
- Safari running without media;
- one media tab;
- multiple media tabs;
- changing page title;
- changing domain;
- tab close;
- tab navigation;
- audio-playing state changes;
- extension reconnect after reload;
- duplicate/rapid browser events;
- metadata privacy boundaries.

Critically, test identity versus routability independently:
- identified but not independently routable;
- identified and independently routable;
- generic Safari fallback.

## 16. Persistence Tests

Test:
- normal save/load;
- atomic replacement;
- interrupted write;
- backup rotation;
- schema migration;
- unknown fields;
- missing fields;
- corrupted file;
- partial configuration;
- imported graph references to unavailable devices;
- cross-machine import with unresolved identities.

Persistence tests must not mutate user production configuration.

## 17. Automation Tests

Test event → condition → action pipeline.

Scenarios:
- device connect;
- app launch;
- app begins playing;
- profile activation;
- source metadata change;
- compound AND/OR/NOT condition;
- rule priority;
- specificity;
- manual override;
- expiration;
- duplicate event suppression;
- conflict detection;
- oscillation detection;
- dry-run;
- simulated event;
- failed action and rollback.

## 18. UI Testing

UI tests should validate behavior, not pixel perfection alone.

Mixer:
- source appears;
- output appears;
- route displayed;
- add/remove route;
- master gain;
- route gain;
- mute;
- solo;
- diagnostics;
- profile activation;
- menu-bar actions.

Graph:
- node creation;
- selection;
- multi-select;
- connection creation;
- invalid connection feedback;
- route editing;
- node deletion;
- undo/redo;
- zoom/pan;
- search;
- inspector;
- layout persistence.

## 19. Fault Injection

Faults to inject:
- output disconnect;
- output disappearance during graph transition;
- source quit during processing;
- Core Audio notification loss where simulation is possible;
- backend initialization failure;
- driver unavailable;
- driver crash;
- corrupted IPC message;
- stale graph revision;
- invalid automation action;
- denied permission;
- Safari extension unavailable;
- sleep/wake;
- audio subsystem restart;
- configuration corruption.

Expected behavior is not merely "no crash"; the system must maintain explicit desired/actual state and preserve unaffected branches.

## 20. Fuzz Testing

Graph fuzzing:
- random nodes;
- random ports;
- random valid/invalid edges;
- random parameter values;
- large graph sizes;
- repeated mutation sequences.

Serializer fuzzing:
- malformed JSON/binary data if used;
- wrong schema versions;
- duplicate IDs;
- missing references;
- extreme numeric values.

IPC fuzzing:
- malformed commands;
- unknown operations;
- invalid revision;
- oversized payloads;
- repeated requests;
- unauthorized request attempts.

Automation fuzzing:
- deeply nested conditions within safe limits;
- conflicting actions;
- recursive rule triggers;
- rapid event sequences.

## 21. Property-Based Invariants

Important invariants:
- executable graph contains no forbidden cycles;
- every executable connection has compatible ports;
- route IDs remain unique;
- saved and loaded graphs preserve topology semantics;
- failed graph compilation does not replace last known-good execution graph;
- same command from same revision is idempotent where defined;
- disabled components do not become active accidentally;
- native-first policy never selects driver when native satisfies equal or better policy requirements unless explicitly overridden;
- inactive UI cannot keep visualization loops alive;
- desired state may differ from actual state only through documented reconciliation states.

## 22. Performance Benchmarks

Benchmark scenarios:

1. UI open, zero active routes.
2. UI closed, zero active routes.
3. UI closed, one native route.
4. UI closed, one driver route.
5. Ten active routes.
6. Many-to-many routing.
7. Active buses and DSP.
8. Large graph with dormant branches.
9. Safari integration active.
10. Automation waiting for events.

Measure:
- CPU usage;
- resident memory;
- CPU wakeups;
- thread count;
- audio callback duration;
- deadline misses;
- underruns/overruns;
- graph compile duration;
- startup time;
- recovery time;
- battery/power indicators where measurable.

Benchmarks must be reproducible and record hardware/software environment.

## 23. Endurance

Routine endurance target: multiple hours.

Release-candidate endurance target: 24 hours for the most critical active-routing configurations where practical.

During endurance, collect:
- memory growth;
- CPU drift;
- wakeup drift;
- buffer errors;
- route state divergence;
- device reconnection behavior;
- log growth;
- thermal/power anomalies where measurable.

## 24. Security Testing

Validate:
- XPC peer authorization;
- invalid client rejection;
- driver command authorization;
- privilege minimization;
- no sensitive metadata leakage into diagnostics;
- secure driver installation/update flow;
- malformed configuration handling;
- malicious automation payload handling;
- path traversal prevention for imports/exports;
- safe file permissions.

## 25. Regression Policy

Every release-blocking bug gets:
1. reproduction case;
2. root-cause classification;
3. automated regression test;
4. documentation update if architecture/behavior changed;
5. changelog entry where user-visible.

## 26. CI Gates

Required gates for merge:
- build;
- unit tests;
- core component tests;
- formatting/linting;
- static analysis;
- serialization compatibility tests;
- critical performance checks;
- security checks appropriate to the target.

Mac-specific integration gates run on Apple Silicon macOS runners where available.

## 27. Release Gates

A release candidate must have:
- all critical automated tests passing;
- supported macOS builds validated;
- representative Apple Silicon hardware validation;
- no known release-blocking audio correctness defects;
- real-time safety review;
- performance budget review;
- driver compatibility review if driver is shipped;
- migration tests;
- recovery/fault tests;
- updated requirement traceability;
- updated architecture documents and ADRs.

## 28. Test Artifacts

Store reproducible test assets separately from production user data:
- reference signals;
- expected analysis results;
- hardware test reports;
- benchmark JSON/CSV;
- compatibility matrix;
- failure reproductions;
- performance baselines;
- driver test fixtures.

## 29. Evidence Standards

A claim such as "route works" requires evidence appropriate to the claim.

Examples:
- UI behavior → automated UI test.
- Numerical gain behavior → DSP test.
- Bluetooth compatibility → hardware evidence.
- Safari tab identity → Safari integration test.
- driver recovery → driver/system integration evidence.
- low-resource idle behavior → measured benchmark.

Listening by itself is insufficient evidence for numerical correctness.

## 30. Exit Criteria by Layer

Routing core exit:
- all invariants pass;
- deterministic graph operations;
- persistence round trips;
- fuzz baseline passes.

Audio engine exit:
- numerical signal suite passes;
- real-time safety review passes;
- stable long-duration tests;
- documented latency/format contracts.

Native backend exit:
- representative hardware works;
- hot-plug/recovery works;
- capability negotiation tested.

Driver exit:
- installation/removal tested;
- protocol versioning tested;
- fault recovery tested;
- no uncontrolled CPU/resource behavior.

Product V1 exit:
- critical requirements mapped to passing tests;
- performance targets met;
- user workflows completed end to end;
- release criteria satisfied.

## 31. Testing Anti-Patterns

Do not:
- test only the happy path;
- use UI tests to prove DSP correctness;
- use listening tests as the sole audio correctness test;
- depend exclusively on one physical Mac;
- leave platform assumptions undocumented;
- allow flaky tests to remain silently quarantined;
- benchmark with unrelated background workloads without recording them;
- make driver presence a hidden prerequisite for native-only features;
- use unlimited stress/fuzz generation in CI.

## 32. Continuous Improvement

The test system itself is versioned. Coverage quality should improve through:
- failure-derived regression tests;
- new Core Audio compatibility discoveries;
- new Apple Silicon hardware;
- new macOS releases;
- observed performance regressions;
- new routing primitives;
- driver protocol changes.

The desired outcome is not maximal test count. It is high confidence that AudioRouter remains correct, stable, efficient, explainable, and recoverable as its architecture expands.
