import Testing
import Foundation
import AudioRouterCore
import AudioRouterDiagnostics
import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("Phase 2 Deep Audit Remediation Tests (P2-009 through P2-019)")
struct Phase2DeepAuditVerificationTests {

    // MARK: - P2-009: Authoritative Port Objects on GraphNode & Port Validation

    @Test("P2-009: All GraphNode types declare authoritative input and output ports")
    func testGraphNodeAuthoritativePorts() {
        let sID = SourceID()
        let dID = DestinationID()
        let bID = BusID()
        let mID = NodeID()
        let spID = NodeID()
        let pID = NodeID()

        let srcNode = GraphNode.source(SourceNode(id: sID, displayName: "Mic"))
        let dstNode = GraphNode.destination(DestinationNode(id: dID, displayName: "Headphones"))
        let busNode = GraphNode.bus(BusNode(id: bID, displayName: "MasterBus", channelCount: 2))
        let mixNode = GraphNode.mixer(MixerNode(id: mID, displayName: "MainMixer", channelCount: 2))
        let splitNode = GraphNode.splitter(SplitterNode(id: spID, displayName: "AuxSplitter", channelCount: 2))
        let procNode = GraphNode.processor(ProcessorNode(id: pID, displayName: "EQ"))

        #expect(!srcNode.ports.isEmpty)
        #expect(srcNode.outputPorts.count == 1)
        #expect(srcNode.inputPorts.isEmpty)
        #expect(srcNode.defaultOutputPort != nil)

        #expect(!dstNode.ports.isEmpty)
        #expect(dstNode.inputPorts.count == 1)
        #expect(dstNode.outputPorts.isEmpty)
        #expect(dstNode.defaultInputPort != nil)

        #expect(busNode.inputPorts.count == 1)
        #expect(busNode.outputPorts.count == 1)

        #expect(mixNode.inputPorts.count == 1)
        #expect(mixNode.outputPorts.count == 1)

        #expect(splitNode.inputPorts.count == 1)
        #expect(splitNode.outputPorts.count == 1)

        #expect(procNode.inputPorts.count == 1)
        #expect(procNode.outputPorts.count == 1)
    }

    @Test("P2-009: GraphValidator rejects connections referencing nonexistent or mismatched ports")
    func testGraphValidatorPortEnforcement() {
        let validator = GraphValidator()
        let sID = SourceID()
        let dID = DestinationID()
        let nSrc = NodeID(rawValue: sID.rawValue)
        let nDst = NodeID(rawValue: dID.rawValue)

        let src = Source(id: sID, displayName: "Src", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.test.src"))
        let dst = Destination(id: dID, displayName: "Dst", kind: .physicalOutput)

        let srcNode = SourceNode(id: sID, displayName: "Src")
        let dstNode = DestinationNode(id: dID, displayName: "Dst")

        // 1. Nonexistent port rejection
        let fakePortID = GraphPortID()
        let badConn = DAGConnection(
            sourceNodeID: nSrc,
            sourcePortID: fakePortID,
            destinationNodeID: nDst,
            destinationPortID: nil
        )

        let graphWithBadPort = RoutingGraph(
            sourceEntities: [sID: src],
            destinationEntities: [dID: dst],
            nodeCatalog: [nSrc: .source(srcNode), nDst: .destination(dstNode)],
            connections: [badConn]
        )

        #expect(throws: AudioRouterError.self) {
            try validator.validate(graph: graphWithBadPort)
        }

        // 2. Port direction mismatch (connecting an input port as source)
        let inputPortID = dstNode.ports[0].id
        let mismatchedConn = DAGConnection(
            sourceNodeID: nSrc,
            sourcePortID: inputPortID,
            destinationNodeID: nDst,
            destinationPortID: nil
        )

        let graphWithMismatchedPort = RoutingGraph(
            sourceEntities: [sID: src],
            destinationEntities: [dID: dst],
            nodeCatalog: [
                nSrc: .source(SourceNode(id: sID, displayName: "Src", ports: [GraphPort(id: inputPortID, nodeID: nSrc, direction: .input)])),
                nDst: .destination(dstNode)
            ],
            connections: [mismatchedConn]
        )

        #expect(throws: AudioRouterError.self) {
            try validator.validate(graph: graphWithMismatchedPort)
        }
    }

    // MARK: - P2-010: Cross-Path Deduplication Between Routes and Connections

    @Test("P2-010: GraphValidator strictly rejects duplicate paths defined in both routes and connections")
    func testGraphValidatorCrossPathDeduplication() {
        let validator = GraphValidator()
        let sID = SourceID()
        let dID = DestinationID()
        let nSrc = NodeID(rawValue: sID.rawValue)
        let nDst = NodeID(rawValue: dID.rawValue)

        let src = Source(id: sID, displayName: "Src", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.test.src"))
        let dst = Destination(id: dID, displayName: "Dst", kind: .physicalOutput)
        let route = Route(sourceID: sID, destinationID: dID, gain: 1.0)

        let explicitConn = DAGConnection(
            id: UUID(),
            sourceNodeID: nSrc,
            destinationNodeID: nDst,
            gain: 1.0
        )

        let graphWithDuplicatePaths = RoutingGraph(
            sourceEntities: [sID: src],
            destinationEntities: [dID: dst],
            routeEntities: [route.id: route],
            nodeCatalog: [
                nSrc: .source(SourceNode(id: sID, displayName: "Src")),
                nDst: .destination(DestinationNode(id: dID, displayName: "Dst"))
            ],
            connections: [explicitConn]
        )

        #expect(throws: AudioRouterError.self) {
            try validator.validate(graph: graphWithDuplicatePaths)
        }
    }

    // MARK: - P2-011: Semantic Channel-Layout Remapping

    @Test("P2-011: Semantic channel layout remapping correctly resolves multichannel downmixing")
    func testSemanticChannelLayoutRemapping() {
        let surroundLayout = ChannelLayoutDescriptor.surround5_1
        let stereoLayout = ChannelLayoutDescriptor.stereo

        let mapping = ChannelMapping.standardMapping(from: surroundLayout, to: stereoLayout)
        let resolved = mapping.resolved(sourceLayout: surroundLayout, destinationLayout: stereoLayout)

        #expect(resolved.mappings.count == 6)
        // Center channel (inputLabel == .center) maps to Left (0) and Right (1) with 0.7071 (-3dB) gain
        let centerToLeft = resolved.mappings.first { $0.inputLabel == .center && $0.outputChannel == 0 }
        let centerToRight = resolved.mappings.first { $0.inputLabel == .center && $0.outputChannel == 1 }

        #expect(centerToLeft != nil)
        #expect(centerToRight != nil)
        #expect(abs((centerToLeft?.gain ?? 0) - 0.7071) < 0.01)
        #expect(abs((centerToRight?.gain ?? 0) - 0.7071) < 0.01)
    }

    // MARK: - P2-012: Per-Edge Resampling in Intermediate DAG Evaluator

    @Test("P2-012: DeterministicGraphEvaluator performs per-edge sample rate conversion")
    func testIntermediateDAGPerEdgeResampling() throws {
        let evaluator = DeterministicGraphEvaluator()
        let nSrc = NodeID()
        let nDst = NodeID()

        let nodes: [NodeID: GraphNode] = [
            nSrc: .source(SourceNode(id: SourceID(rawValue: nSrc.rawValue), displayName: "44.1kHz Source")),
            nDst: .destination(DestinationNode(id: DestinationID(rawValue: nDst.rawValue), displayName: "48kHz Dest"))
        ]

        let conns = [
            DAGConnection(sourceNodeID: nSrc, destinationNodeID: nDst)
        ]

        let nodeFormats: [NodeID: AudioFormatDescriptor] = [
            nSrc: AudioFormatDescriptor(sampleRate: 44100.0, channelCount: 2, bitDepth: 32, isFloat: true, isInterleaved: false),
            nDst: AudioFormatDescriptor(sampleRate: 48000.0, channelCount: 2, bitDepth: 32, isFloat: true, isInterleaved: false)
        ]

        // 441 samples at 44.1kHz = 10ms -> should resample to 480 samples at 48kHz
        let inputBuffer = DeterministicSignalGenerator.sine(channels: 2, frames: 441, frequency: 440.0, sampleRate: 44100.0, amplitude: 0.8)

        let result = try evaluator.evaluate(
            nodes: nodes,
            connections: conns,
            sourceInputs: [nSrc: inputBuffer],
            frameCount: 441,
            nodeFormats: nodeFormats
        )

        let outBuf = try #require(result.output(for: nDst))
        #expect(outBuf.frameCount == 480)
        #expect(outBuf.channelCount == 2)
        #expect(abs(outBuf.peak() - 0.8) < 0.05)
    }

    // MARK: - P2-013: Authoritative Safety Policy Configuration & Enforcement

    @Test("P2-013: RoutingGraph outputSafetyPolicy flows authoritatively into ExecutionPlan and Runtime")
    func testAuthoritativeSafetyPolicyPropagation() async throws {
        let sID = SourceID()
        let dID = DestinationID()
        let speakerUID = DeviceUID("StudioSpeakers")

        let dev = DeviceRecord(
            uid: speakerUID,
            objectID: 101,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2
        )

        let spec = RouteExecutionSpec(
            routeID: RouteID(),
            processObjectID: 5001,
            outputDevice: dev,
            configuration: RouteConfiguration(gain: 3.0) // 3x overdrive
        )

        // Graph with explicit softSaturate safety policy
        let plan = ExecutionPlan(
            routes: [spec],
            sourceBindings: [SourceBinding(sourceID: sID, processObjectID: 5001)],
            destinationBindings: [DestinationBinding(destinationID: dID, deviceUID: speakerUID.rawValue)],
            safetyPolicy: .softSaturate
        )

        #expect(plan.safetyPolicy == .softSaturate)

        let runtime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 256, isLimiterEnabled: true)
        try await runtime.apply(plan)

        #expect(await runtime.safetyPolicy == .softSaturate)

        let overdrivenSine = DeterministicSignalGenerator.sine(channels: 2, frames: 256, frequency: 440.0, sampleRate: 48000.0, amplitude: 1.0)
        await runtime.setSourceBuffer(sourceID: sID, buffer: overdrivenSine)

        let rendered = try await runtime.tick(frameCount: 256)
        let out = try #require(rendered[dID])

        // Soft saturate rounds peaks cleanly to <= 1.0
        #expect(out.peak() <= 1.0)
        #expect(!out.isSilent())
    }

    // MARK: - P2-014: Evaluated Connection Outputs for Route Metering

    @Test("P2-014: DeterministicGraphEvaluator connectionOutputs records route metrics accurately")
    func testEvaluatedConnectionOutputsRouteMetering() throws {
        let evaluator = DeterministicGraphEvaluator()
        let nSrc = NodeID()
        let nDst = NodeID()
        let connID = UUID()

        let nodes: [NodeID: GraphNode] = [
            nSrc: .source(SourceNode(id: SourceID(rawValue: nSrc.rawValue), displayName: "Source")),
            nDst: .destination(DestinationNode(id: DestinationID(rawValue: nDst.rawValue), displayName: "Dest"))
        ]

        let conn = DAGConnection(
            id: connID,
            sourceNodeID: nSrc,
            destinationNodeID: nDst,
            gain: 0.5,
            pan: -1.0 // Full left pan
        )

        let sineBuf = DeterministicSignalGenerator.sine(channels: 2, frames: 128, frequency: 440.0, sampleRate: 48000.0, amplitude: 1.0)

        let result = try evaluator.evaluate(
            nodes: nodes,
            connections: [conn],
            sourceInputs: [nSrc: sineBuf],
            frameCount: 128
        )

        let connOutput = try #require(result.connectionOutput(for: connID))
        #expect(connOutput.channelCount == 2)
        // Left channel should have gain 0.5 * 1.0 = 0.5, right channel should be 0.0 due to full left pan
        #expect(abs(connOutput.channels[0].max()! - 0.5) < 0.05)
        #expect(connOutput.channels[1].max()! == 0.0)
    }

    // MARK: - P2-015: Explicit Graph-Only Endpoints Synthesis

    @Test("P2-015: GraphCompiler synthesizes bindings and formats for pure DAG endpoints")
    func testGraphCompilerPureDAGEndpointSynthesis() async throws {
        let compiler = GraphCompiler()
        let sID = SourceID()
        let dID = DestinationID()
        let nSrc = NodeID(rawValue: sID.rawValue)
        let nDst = NodeID(rawValue: dID.rawValue)

        let srcNode = SourceNode(id: sID, displayName: "PureApp")
        let dstNode = DestinationNode(id: dID, displayName: "PureOutput")

        let conn = DAGConnection(sourceNodeID: nSrc, destinationNodeID: nDst)

        let graph = RoutingGraph(
            sourceEntities: [sID: Source(id: sID, displayName: "PureApp", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.example.pure"))],
            destinationEntities: [dID: Destination(id: dID, displayName: "PureOutput", platformUID: "PureUID", kind: .physicalOutput)],
            nodeCatalog: [
                nSrc: .source(srcNode),
                nDst: .destination(dstNode)
            ],
            connections: [conn]
        )

        let dev = DeviceRecord(
            uid: DeviceUID("PureUID"),
            objectID: 8888,
            name: "PureOutput",
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            isAlive: true
        )

        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(
            bundleID: "com.example.pure",
            displayName: "PureApp",
            pid: 7777,
            objectID: 7777
        )

        let devProvider = SimulatedDeviceProvider()
        devProvider.attachDevice(dev)

        let plan = try await compiler.compile(graph: graph, deviceProvider: devProvider, processProvider: procProvider)

        #expect(!plan.sourceBindings.isEmpty)
        #expect(plan.sourceBindings.contains(where: { $0.sourceID == sID }))

        #expect(!plan.destinationBindings.isEmpty)
        #expect(plan.destinationBindings.contains(where: { $0.destinationID == dID }))

        #expect(plan.nodeFormats[nSrc] != nil)
        #expect(plan.nodeFormats[nDst] != nil)
    }

    // MARK: - P2-012: Intermediate Node Format Propagation in GraphCompiler

    @Test("P2-012: GraphCompiler propagates sample rates through intermediate nodes (Source 44.1k → Bus → Processor → Dest 48k)")
    func testIntermediateNodeFormatPropagation_BusProcessorChain() async throws {
        let compiler = GraphCompiler()
        let sID = SourceID()
        let dID = DestinationID()
        let busID = BusID()
        let procID2 = NodeID()
        let nSrc = NodeID(rawValue: sID.rawValue)
        let nBus = NodeID(rawValue: busID.rawValue)
        let nProc = procID2
        let nDst = NodeID(rawValue: dID.rawValue)

        let srcNode = SourceNode(id: sID, displayName: "Src44")
        let dstNode = DestinationNode(id: dID, displayName: "Dst48")
        let busNode2 = BusNode(id: busID, displayName: "MainBus", channelCount: 2)
        let procNode = ProcessorNode(id: procID2, displayName: "Gain")

        let graph = RoutingGraph(
            sourceEntities: [sID: Source(
                id: sID,
                displayName: "Src44",
                kind: .application,
                identity: SourceIdentity(bundleIdentifier: "com.test.src44"),
                format: AudioFormatDescriptor(sampleRate: 44100.0, channelCount: 2, bitDepth: 32, isFloat: true, isInterleaved: false)
            )],
            destinationEntities: [dID: Destination(id: dID, displayName: "Dst48", platformUID: "UID48K", kind: .physicalOutput)],
            nodeCatalog: [
                nSrc: .source(srcNode),
                nBus: .bus(busNode2),
                nProc: .processor(procNode),
                nDst: .destination(dstNode)
            ],
            connections: [
                DAGConnection(sourceNodeID: nSrc, destinationNodeID: nBus),
                DAGConnection(sourceNodeID: nBus, destinationNodeID: nProc),
                DAGConnection(sourceNodeID: nProc, destinationNodeID: nDst)
            ]
        )

        let dev = DeviceRecord(
            uid: DeviceUID("UID48K"),
            objectID: 3001,
            name: "Dst48",
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            isAlive: true
        )

        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(bundleID: "com.test.src44", displayName: "Src44", pid: 4001, objectID: 4001)
        let devProvider = SimulatedDeviceProvider()
        devProvider.attachDevice(dev)

        let plan = try await compiler.compile(graph: graph, deviceProvider: devProvider, processProvider: procProvider)

        // Source must have native 44.1 kHz format
        let srcFmt = try #require(plan.nodeFormats[nSrc])
        #expect(abs(srcFmt.sampleRate - 44100.0) < 1.0)

        // Destination must have physical 48 kHz format
        let dstFmt = try #require(plan.nodeFormats[nDst])
        #expect(abs(dstFmt.sampleRate - 48000.0) < 1.0)

        // Intermediate nodes (Bus, Processor) must have been assigned the downstream 48 kHz rate
        let busFmt = try #require(plan.nodeFormats[nBus])
        #expect(abs(busFmt.sampleRate - 48000.0) < 1.0, "Bus should inherit destination 48 kHz rate")

        let procFmt = try #require(plan.nodeFormats[nProc])
        #expect(abs(procFmt.sampleRate - 48000.0) < 1.0, "Processor should inherit destination 48 kHz rate")
    }

    // MARK: - P2-013: Authoritative Safety Policy & Diagnostic Unsafe Mode

    @Test("P2-013: Production default enforces plan.safetyPolicy; isDiagnosticUnsafeMode bypasses it")
    func testAuthoritativeSafetyPolicy_ProductionVsDiagnostic() async throws {
        let sID = SourceID()
        let dID = DestinationID()
        let speakerUID = DeviceUID("PolicySpeaker")
        let dev = DeviceRecord(uid: speakerUID, objectID: 200, nominalSampleRate: 48000.0, outputChannelCount: 2)
        let spec = RouteExecutionSpec(
            routeID: RouteID(),
            processObjectID: 6001,
            outputDevice: dev,
            configuration: RouteConfiguration(gain: 3.0) // overdrive 3× → should clip without limiter
        )

        // Plan with hardClip policy
        let plan = ExecutionPlan(
            id: ExecutionPlanID(),
            revision: StateRevision(rawValue: 1),
            routes: [spec],
            sourceBindings: [SourceBinding(sourceID: sID, processObjectID: 6001)],
            destinationBindings: [DestinationBinding(destinationID: dID, deviceUID: speakerUID.rawValue)],
            safetyPolicy: .hardClip
        )

        let sine = DeterministicSignalGenerator.sine(channels: 2, frames: 256, frequency: 440.0, sampleRate: 48000.0, amplitude: 0.8)

        // --- Production mode: policy should be enforced, no clipping ---
        let productionRuntime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 256, isLimiterEnabled: true, safetyPolicy: .hardClip)
        let isProductionUnsafe = await productionRuntime.isDiagnosticUnsafeMode
        #expect(isProductionUnsafe == false)
        await productionRuntime.setSourceBuffer(sourceID: sID, buffer: sine)
        try await productionRuntime.apply(plan)
        _ = try await productionRuntime.tick(frameCount: 256)
        let prodMeter = try #require(await productionRuntime.destinationMeter(for: dID))
        #expect(prodMeter.peakLinear <= 1.0, "Production mode must enforce hardClip, no values above 1.0")
        #expect(prodMeter.isClipping == false)

        // --- Diagnostic unsafe mode: .passthrough, clipping observable ---
        let diagnosticRuntime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 256, isLimiterEnabled: false, safetyPolicy: .hardClip)
        let isDiagUnsafe = await diagnosticRuntime.isDiagnosticUnsafeMode
        #expect(isDiagUnsafe == true)
        await diagnosticRuntime.setSourceBuffer(sourceID: sID, buffer: sine)
        try await diagnosticRuntime.apply(plan)
        _ = try await diagnosticRuntime.tick(frameCount: 256)
        let diagMeter = try #require(await diagnosticRuntime.destinationMeter(for: dID))
        #expect(diagMeter.peakLinear > 1.0, "Diagnostic unsafe mode must allow clipping observation")

        // --- isDiagnosticUnsafeMode toggling ---
        await productionRuntime.setDiagnosticUnsafeMode(true)
        let limiterDisabled = await productionRuntime.isLimiterEnabled
        #expect(limiterDisabled == false)
        await productionRuntime.setLimiterEnabled(true)
        let diagUnsafeAfterToggle = await productionRuntime.isDiagnosticUnsafeMode
        #expect(diagUnsafeAfterToggle == false)
    }

    // MARK: - P2-014: Fully Processed Route Metering Across Intermediate Topologies

    @Test("P2-014: Route meter reflects bus gain and processor gain, not raw scaled source")
    func testProcessedRouteMeteringAcrossIntermediateTopology() async throws {
        // Build a plan: Source → Bus (gain 0.5) → Destination
        // Route has gain 1.0. Meter should show 0.5× source amplitude (bus gain applied), not 1.0×.
        let sID = SourceID()
        let dID = DestinationID()
        let busID2 = BusID()
        let nSrc = NodeID(rawValue: sID.rawValue)
        let nBus = NodeID(rawValue: busID2.rawValue)
        let nDst = NodeID(rawValue: dID.rawValue)
        let speakerUID = DeviceUID("MeterSpeaker")
        let routeID = RouteID()
        let dev = DeviceRecord(uid: speakerUID, objectID: 300, nominalSampleRate: 48000.0, outputChannelCount: 2)

        let spec = RouteExecutionSpec(
            routeID: routeID,
            processObjectID: 7001,
            outputDevice: dev,
            configuration: RouteConfiguration(gain: 1.0) // unity route gain
        )

        let plan = ExecutionPlan(
            id: ExecutionPlanID(),
            revision: StateRevision(rawValue: 1),
            routes: [spec],
            sourceBindings: [SourceBinding(sourceID: sID, processObjectID: 7001)],
            destinationBindings: [DestinationBinding(destinationID: dID, deviceUID: speakerUID.rawValue)],
            nodes: [
                nSrc: .source(SourceNode(id: sID, displayName: "S")),
                nBus: .bus(BusNode(id: busID2, displayName: "B", channelCount: 2, gain: 0.5)),
                nDst: .destination(DestinationNode(id: dID, displayName: "D"))
            ],
            connections: [
                DAGConnection(sourceNodeID: nSrc, destinationNodeID: nBus),
                DAGConnection(sourceNodeID: nBus, destinationNodeID: nDst)
            ],
            safetyPolicy: .passthrough
        )

        let runtime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 256, isLimiterEnabled: true, safetyPolicy: .passthrough)
        let amplitude: Float = 0.6
        let sine = DeterministicSignalGenerator.sine(channels: 2, frames: 256, frequency: 440.0, sampleRate: 48000.0, amplitude: amplitude)
        await runtime.setSourceBuffer(sourceID: sID, buffer: sine)
        try await runtime.apply(plan)
        _ = try await runtime.tick(frameCount: 256)

        let routeMeter = await runtime.routeMeter(for: routeID)
        let routePeak = routeMeter?.peakLinear ?? 0.0
        // Expected: amplitude × busGain = 0.6 × 0.5 = 0.3 (±5% tolerance)
        let expected: Float = amplitude * 0.5
        #expect(abs(routePeak - expected) < 0.05,
            "Route meter peak \(routePeak) should reflect bus gain (expected ~\(expected))")
    }

    // MARK: - P2-015: Aggregate Device Resource Quota Accounting

    @Test("P2-015: maxAggregateDevices quota is allocated on apply and released on plan replacement")
    func testAggregateDeviceQuotaAccounting_Lifecycle() async throws {
        let failures = SimulationFailureInjector()
        // Allow exactly 1 destination (aggregate device) at a time
        await failures.setResourceLimit(.maxAggregateDevices, max: 1)

        let sID = SourceID()
        let dID = DestinationID()
        let speakerUID = DeviceUID("QuotaSpeaker")
        let dev = DeviceRecord(uid: speakerUID, objectID: 400, nominalSampleRate: 48000.0, outputChannelCount: 2)

        let spec = RouteExecutionSpec(
            routeID: RouteID(),
            processObjectID: 8001,
            outputDevice: dev,
            configuration: RouteConfiguration(gain: 1.0)
        )
        let plan = ExecutionPlan(
            id: ExecutionPlanID(),
            revision: StateRevision(rawValue: 1),
            routes: [spec],
            sourceBindings: [SourceBinding(sourceID: sID, processObjectID: 8001)],
            destinationBindings: [DestinationBinding(destinationID: dID, deviceUID: speakerUID.rawValue)]
        )

        let runtime = SimulatedAudioRuntime(
            sampleRate: 48000.0, bufferSize: 256,
            isLimiterEnabled: true,
            failureInjector: failures
        )

        // First apply: should succeed (1 dest ≤ max 1)
        try await runtime.apply(plan)

        // Second apply with a different plan that also has 1 destination:
        // should succeed because previous plan's allocation is released before new one is added.
        let plan2 = ExecutionPlan(
            id: ExecutionPlanID(),
            revision: StateRevision(rawValue: 2),
            routes: [spec],
            sourceBindings: [SourceBinding(sourceID: sID, processObjectID: 8001)],
            destinationBindings: [DestinationBinding(destinationID: dID, deviceUID: speakerUID.rawValue)]
        )
        try await runtime.apply(plan2)

        // Now set limit to 0 to force exhaustion on a third apply
        await failures.setResourceLimit(.maxAggregateDevices, max: 0)
        let plan3 = ExecutionPlan(
            id: ExecutionPlanID(),
            revision: StateRevision(rawValue: 3),
            routes: [spec],
            sourceBindings: [SourceBinding(sourceID: sID, processObjectID: 8001)],
            destinationBindings: [DestinationBinding(destinationID: dID, deviceUID: speakerUID.rawValue)]
        )
        do {
            try await runtime.apply(plan3)
            Issue.record("Expected maxAggregateDevices exhaustion error but apply succeeded")
        } catch {
            #expect(await failures.didTrigger(.resourceExhaustion(limitType: .maxAggregateDevices)))
        }
    }

    // MARK: - P2-016: Source Node Port Layout Derivation for Multichannel/Surround

    @Test("P2-016: Source node port layout derives from actual Source format (5.1 surround)")
    func testSourceNodeLayoutDerivation_Multichannel51() async throws {
        let compiler = GraphCompiler()
        let sID = SourceID()
        let dID = DestinationID()
        let rID = RouteID()

        let format51 = AudioFormatDescriptor(
            sampleRate: 48000.0,
            channelCount: 6,
            bitDepth: 32,
            isFloat: true,
            isInterleaved: false
        )
        #expect(format51.channelLayout == .surround51)

        let src = Source(
            id: sID,
            displayName: "SurroundPlayer",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.test.surround"),
            capabilities: SourceCapabilities(),
            format: format51
        )
        let dst = Destination(
            id: dID,
            displayName: "StereoSpeakers",
            kind: .physicalOutput,
            capabilities: DestinationCapabilities(outputChannelCount: 2)
        )
        let route = Route(
            id: rID,
            sourceID: sID,
            destinationID: dID,
            channelMapping: .stereoDirect
        )

        let graph = RoutingGraph(
            sourceEntities: [sID: src],
            destinationEntities: [dID: dst],
            routeEntities: [rID: route]
        )

        let dev = DeviceRecord(
            uid: DeviceUID("StereoSpeakers"),
            objectID: 200,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2
        )

        let devProvider = SimulatedDeviceProvider()
        devProvider.attachDevice(dev)
        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(
            bundleID: "com.test.surround",
            displayName: "SurroundPlayer",
            pid: 1234,
            objectID: 5001
        )

        let plan = try await compiler.compile(
            graph: graph,
            deviceProvider: devProvider,
            processProvider: procProvider
        )

        let sNode = plan.nodes[NodeID(rawValue: sID.rawValue)]
        #expect(sNode != nil)
        #expect(sNode?.channelLayout == .surround51)
        let outPort = sNode?.outputPorts.first
        #expect(outPort != nil)
        #expect(outPort?.channelLayout == .surround51)
    }

    // MARK: - P2-017: Multichannel Processor Node Execution

    @Test("P2-017: Multichannel processor node evaluates all channels without 2-channel truncation")
    func testProcessorNodeMultichannelExecution() throws {
        let evaluator = DeterministicGraphEvaluator()
        let sID = NodeID()
        let pID = NodeID()
        let dID = NodeID()

        let srcNode = GraphNode.source(SourceNode(
            id: SourceID(rawValue: sID.rawValue),
            displayName: "SurroundSource",
            channelLayout: .surround51
        ))
        let procNode = GraphNode.processor(ProcessorNode(
            id: pID,
            displayName: "SurroundGain",
            channelCount: 6,
            gain: 0.5,
            channelLayout: .surround51
        ))
        let dstNode = GraphNode.destination(DestinationNode(
            id: DestinationID(rawValue: dID.rawValue),
            displayName: "SurroundDest",
            capabilities: DestinationCapabilities(outputChannelCount: 6)
        ))

        let nodes: [NodeID: GraphNode] = [
            sID: srcNode,
            pID: procNode,
            dID: dstNode
        ]

        // 6-to-6 direct 1:1 mapping
        var mappings: [ChannelMap] = []
        for i in 0..<6 {
            mappings.append(ChannelMap(inputChannel: i, outputChannel: i, gain: 1.0))
        }
        let map6x6 = ChannelMapping(mappings: mappings)

        let conn1 = DAGConnection(
            sourceNodeID: sID,
            destinationNodeID: pID,
            channelMapping: map6x6
        )
        let conn2 = DAGConnection(
            sourceNodeID: pID,
            destinationNodeID: dID,
            channelMapping: map6x6
        )

        // 6 channels, each with a unique amplitude
        var channels: [[Float]] = []
        for c in 0..<6 {
            let val = Float(c + 1) * 0.1
            channels.append(Array(repeating: val, count: 64))
        }
        let inputBuf = DeterministicAudioBuffer(channels: channels)
        #expect(inputBuf.channelCount == 6)

        let result = try evaluator.evaluate(
            nodes: nodes,
            connections: [conn1, conn2],
            sourceInputs: [sID: inputBuf],
            frameCount: 64,
            safetyPolicy: .passthrough
        )

        guard let procOut = result.output(for: pID) else {
            Issue.record("Processor node produced no output")
            return
        }

        #expect(procOut.channelCount == 6, "Processor node must preserve all 6 channels, not truncate to 2")
        for c in 0..<6 {
            let expected = Float(c + 1) * 0.1 * 0.5
            let actual = procOut.channels[c][0]
            #expect(abs(actual - expected) < 1e-5, "Channel \(c) output should be scaled by processor gain")
        }

        guard let dstOut = result.output(for: dID) else {
            Issue.record("Destination node produced no output")
            return
        }
        #expect(dstOut.channelCount == 6)
    }

    // MARK: - P2-018: Explicit Per-Edge Negotiated Format Contracts

    @Test("P2-018: ExecutionPlan contains explicit per-edge format contracts with accurate SRC flags")
    func testExecutionPlanEdgeContracts() async throws {
        let compiler = GraphCompiler()
        let sID = SourceID()
        let dID = DestinationID()
        let rID = RouteID()

        // 44.1 kHz source
        let srcFmt = AudioFormatDescriptor(sampleRate: 44100.0, channelCount: 2, bitDepth: 32, isFloat: true, isInterleaved: false)
        let src = Source(
            id: sID,
            displayName: "App44k",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.test.app44"),
            format: srcFmt
        )
        // 48 kHz destination
        let dst = Destination(
            id: dID,
            displayName: "Dev48k",
            kind: .physicalOutput,
            capabilities: DestinationCapabilities(outputChannelCount: 2)
        )
        let route = Route(id: rID, sourceID: sID, destinationID: dID)

        let graph = RoutingGraph(
            sourceEntities: [sID: src],
            destinationEntities: [dID: dst],
            routeEntities: [rID: route]
        )

        let dev = DeviceRecord(uid: DeviceUID("Dev48k"), objectID: 100, nominalSampleRate: 48000.0, outputChannelCount: 2)

        let devProvider = SimulatedDeviceProvider()
        devProvider.attachDevice(dev)
        let procProvider = SimulatedProcessProvider()
        procProvider.launchApplication(
            bundleID: "com.test.app44",
            displayName: "App44k",
            pid: 500,
            objectID: 7001
        )

        let plan = try await compiler.compile(
            graph: graph,
            deviceProvider: devProvider,
            processProvider: procProvider
        )

        #expect(!plan.edgeContracts.isEmpty)
        let connID = plan.connections.first?.id
        #expect(connID != nil)
        if let connID, let contract = plan.edgeContracts[connID] {
            #expect(contract.requiresSampleRateConversion == true)
            #expect(contract.sourceFormat.sampleRate == 44100.0)
            #expect(contract.destinationFormat.sampleRate == 48000.0)
        } else {
            Issue.record("Missing edge contract for connection \(String(describing: connID))")
        }
    }

    // MARK: - P2-019: Sub-DAG Route Meter Isolation

    @Test("P2-019: Sub-DAG isolation isolates reachable intermediate graph nodes")
    func testOptimizedRouteMeterIsolation() {
        // Graph topology:
        // S1 -> Bus1 -> D1
        // S2 -> Bus2 -> D2 (completely independent sub-graph)
        let s1 = NodeID()
        let b1 = NodeID()
        let d1 = NodeID()

        let s2 = NodeID()
        let b2 = NodeID()
        let d2 = NodeID()

        let nodes: [NodeID: GraphNode] = [
            s1: .source(SourceNode(id: SourceID(rawValue: s1.rawValue), displayName: "S1")),
            b1: .bus(BusNode(id: BusID(rawValue: b1.rawValue), displayName: "B1")),
            d1: .destination(DestinationNode(id: DestinationID(rawValue: d1.rawValue), displayName: "D1")),
            s2: .source(SourceNode(id: SourceID(rawValue: s2.rawValue), displayName: "S2")),
            b2: .bus(BusNode(id: BusID(rawValue: b2.rawValue), displayName: "B2")),
            d2: .destination(DestinationNode(id: DestinationID(rawValue: d2.rawValue), displayName: "D2"))
        ]

        let connections: [DAGConnection] = [
            DAGConnection(sourceNodeID: s1, destinationNodeID: b1),
            DAGConnection(sourceNodeID: b1, destinationNodeID: d1),
            DAGConnection(sourceNodeID: s2, destinationNodeID: b2),
            DAGConnection(sourceNodeID: b2, destinationNodeID: d2)
        ]

        let subDAG1 = SimulatedAudioRuntime.computeSubDAG(from: s1, to: d1, nodes: nodes, connections: connections)
        #expect(subDAG1.nodes.count == 3)
        #expect(subDAG1.nodes[s1] != nil)
        #expect(subDAG1.nodes[b1] != nil)
        #expect(subDAG1.nodes[d1] != nil)
        #expect(subDAG1.nodes[s2] == nil)
        #expect(subDAG1.nodes[b2] == nil)
        #expect(subDAG1.nodes[d2] == nil)
        #expect(subDAG1.connections.count == 2)

        // Non-reachable source/destination
        let emptySubDAG = SimulatedAudioRuntime.computeSubDAG(from: s1, to: d2, nodes: nodes, connections: connections)
        #expect(emptySubDAG.nodes.isEmpty)
        #expect(emptySubDAG.connections.isEmpty)
    }
}

