import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterAudio

@Suite("Phase 2 Audit Remediation: General Graph Topology & DAG Evaluator (P2-004)")
struct DeterministicGraphTopologyTests {

    @Test("P2-004: Multi-stage DAG execution (Sources ➔ Bus ➔ Processor ➔ Splitter ➔ Destinations)")
    func testMultiStageDAGExecutionBusProcessorSplitter() throws {
        let evaluator = DeterministicGraphEvaluator()
        let frames = 256

        // 1. Declare Nodes
        let src1ID = NodeID()
        let src2ID = NodeID()
        let busID = NodeID()
        let procID = NodeID()
        let splitID = NodeID()
        let dest1ID = NodeID()
        let dest2ID = NodeID()

        let nodes: [NodeID: GraphNode] = [
            src1ID: .source(SourceNode(id: SourceID(rawValue: src1ID.rawValue), displayName: "Source 1")),
            src2ID: .source(SourceNode(id: SourceID(rawValue: src2ID.rawValue), displayName: "Source 2")),
            busID: .bus(BusNode(id: BusID(rawValue: busID.rawValue), displayName: "Submix Bus", channelCount: 2, gain: 1.5, isMuted: false)),
            procID: .processor(ProcessorNode(id: procID, displayName: "Master EQ/Attenuator", kind: "gain", gain: 0.5, isBypassed: false)),
            splitID: .splitter(SplitterNode(id: splitID, displayName: "Stereo Splitter", channelCount: 2)),
            dest1ID: .destination(DestinationNode(id: DestinationID(rawValue: dest1ID.rawValue), displayName: "Speakers")),
            dest2ID: .destination(DestinationNode(id: DestinationID(rawValue: dest2ID.rawValue), displayName: "Headphones"))
        ]

        // 2. Declare Directed Connections
        let connections: [DAGConnection] = [
            // Sources ➔ Bus
            DAGConnection(sourceNodeID: src1ID, destinationNodeID: busID, gain: 1.0),
            DAGConnection(sourceNodeID: src2ID, destinationNodeID: busID, gain: 1.0),
            // Bus ➔ Processor
            DAGConnection(sourceNodeID: busID, destinationNodeID: procID, gain: 1.0),
            // Processor ➔ Splitter
            DAGConnection(sourceNodeID: procID, destinationNodeID: splitID, gain: 1.0),
            // Splitter ➔ Dest 1 (Branch 1: hard left, gain 1.0)
            DAGConnection(sourceNodeID: splitID, destinationNodeID: dest1ID, gain: 1.0, pan: -1.0),
            // Splitter ➔ Dest 2 (Branch 2: hard right, gain 0.8)
            DAGConnection(sourceNodeID: splitID, destinationNodeID: dest2ID, gain: 0.8, pan: 1.0)
        ]

        // 3. Create Inputs
        let s1Buffer = DeterministicSignalGenerator.sine(channels: 2, frames: frames, frequency: 440.0, sampleRate: 48000.0, amplitude: 0.4)
        let s2Buffer = DeterministicSignalGenerator.sine(channels: 2, frames: frames, frequency: 880.0, sampleRate: 48000.0, amplitude: 0.2)
        let sourceInputs: [NodeID: DeterministicAudioBuffer] = [
            src1ID: s1Buffer,
            src2ID: s2Buffer
        ]

        // 4. Evaluate DAG
        let result = try evaluator.evaluate(
            nodes: nodes,
            connections: connections,
            sourceInputs: sourceInputs,
            frameCount: frames,
            safetyPolicy: .limiter
        )

        // Verify topological order
        let order = result.executionOrder
        let idxSrc1 = try #require(order.firstIndex(of: src1ID))
        let idxSrc2 = try #require(order.firstIndex(of: src2ID))
        let idxBus = try #require(order.firstIndex(of: busID))
        let idxProc = try #require(order.firstIndex(of: procID))
        let idxSplit = try #require(order.firstIndex(of: splitID))
        let idxDest1 = try #require(order.firstIndex(of: dest1ID))
        let idxDest2 = try #require(order.firstIndex(of: dest2ID))

        #expect(idxSrc1 < idxBus)
        #expect(idxSrc2 < idxBus)
        #expect(idxBus < idxProc)
        #expect(idxProc < idxSplit)
        #expect(idxSplit < idxDest1)
        #expect(idxSplit < idxDest2)

        // Verify audio outputs
        let outDest1 = try #require(result.output(for: dest1ID))
        let outDest2 = try #require(result.output(for: dest2ID))

        #expect(outDest1.frameCount == frames)
        #expect(outDest2.frameCount == frames)

        // Dest 1 was panned hard left (pan: -1.0) -> left channel active, right channel silence
        #expect(outDest1.channels[0].contains { abs($0) > 0.01 })
        #expect(outDest1.channels[1].allSatisfy { $0 == 0.0 })

        // Dest 2 was panned hard right (pan: 1.0) -> right channel active, left channel silence
        #expect(outDest2.channels[1].contains { abs($0) > 0.01 })
        #expect(outDest2.channels[0].allSatisfy { $0 == 0.0 })

        // Dest 2 was scaled by 0.8 branch gain
        #expect(outDest2.peak() < outDest1.peak())
    }

    @Test("P2-004: Bus mute propagates through processor and splitter to silence all downstream destinations")
    func testBusMuteDownstreamSilence() throws {
        let evaluator = DeterministicGraphEvaluator()
        let frames = 128

        let srcID = NodeID()
        let busID = NodeID()
        let splitID = NodeID()
        let destID = NodeID()

        // Bus is MUTED
        let nodes: [NodeID: GraphNode] = [
            srcID: .source(SourceNode(id: SourceID(rawValue: srcID.rawValue), displayName: "Source")),
            busID: .bus(BusNode(id: BusID(rawValue: busID.rawValue), displayName: "Bus", channelCount: 2, isMuted: true)),
            splitID: .splitter(SplitterNode(id: splitID, displayName: "Splitter", channelCount: 2)),
            destID: .destination(DestinationNode(id: DestinationID(rawValue: destID.rawValue), displayName: "Dest"))
        ]

        let connections: [DAGConnection] = [
            DAGConnection(sourceNodeID: srcID, destinationNodeID: busID),
            DAGConnection(sourceNodeID: busID, destinationNodeID: splitID),
            DAGConnection(sourceNodeID: splitID, destinationNodeID: destID)
        ]

        let input = DeterministicSignalGenerator.sine(channels: 2, frames: frames, frequency: 440.0, sampleRate: 48000.0, amplitude: 0.8)

        let result = try evaluator.evaluate(
            nodes: nodes,
            connections: connections,
            sourceInputs: [srcID: input],
            frameCount: frames
        )

        let out = try #require(result.output(for: destID))
        #expect(out.channels[0].allSatisfy { $0 == 0.0 })
        #expect(out.channels[1].allSatisfy { $0 == 0.0 })
    }

    @Test("P2-004: Cycle detection throws graphValidationError(.cycleDetected)")
    func testCycleDetectionThrows() {
        let evaluator = DeterministicGraphEvaluator()
        let nodeA = NodeID()
        let nodeB = NodeID()

        let nodes: [NodeID: GraphNode] = [
            nodeA: .bus(BusNode(id: BusID(rawValue: nodeA.rawValue), displayName: "A")),
            nodeB: .bus(BusNode(id: BusID(rawValue: nodeB.rawValue), displayName: "B"))
        ]

        // Cycle: A ➔ B and B ➔ A
        let connections = [
            DAGConnection(sourceNodeID: nodeA, destinationNodeID: nodeB),
            DAGConnection(sourceNodeID: nodeB, destinationNodeID: nodeA)
        ]

        #expect(throws: AudioRouterError.self) {
            try evaluator.evaluate(
                nodes: nodes,
                connections: connections,
                sourceInputs: [:],
                frameCount: 64
            )
        }
    }

    @Test("P2-004: Processor bypass transparently preserves signal without attenuation")
    func testProcessorBypass() throws {
        let evaluator = DeterministicGraphEvaluator()
        let frames = 64

        let srcID = NodeID()
        let procID = NodeID()
        let destID = NodeID()

        // Processor has gain 0.1, BUT isBypassed = true
        let nodes: [NodeID: GraphNode] = [
            srcID: .source(SourceNode(id: SourceID(rawValue: srcID.rawValue), displayName: "Source")),
            procID: .processor(ProcessorNode(id: procID, displayName: "Processor", kind: "gain", gain: 0.1, isBypassed: true)),
            destID: .destination(DestinationNode(id: DestinationID(rawValue: destID.rawValue), displayName: "Dest"))
        ]

        let connections = [
            DAGConnection(sourceNodeID: srcID, destinationNodeID: procID),
            DAGConnection(sourceNodeID: procID, destinationNodeID: destID)
        ]

        let input = DeterministicSignalGenerator.sine(channels: 2, frames: frames, frequency: 440.0, sampleRate: 48000.0, amplitude: 0.8)

        let result = try evaluator.evaluate(
            nodes: nodes,
            connections: connections,
            sourceInputs: [srcID: input],
            frameCount: frames,
            safetyPolicy: .limiter
        )

        let out = try #require(result.output(for: destID))
        // Because processor was bypassed, peak is preserved at 0.8 instead of attenuated to 0.08
        #expect(abs(out.peak() - 0.8) < 0.01)
    }

    @Test("P2-004: SimulatedAudioRuntime executes intermediate node DAG (Source ➔ Bus ➔ Destination) on tick")
    func testSimulatedAudioRuntimeIntermediateBusExecution() async throws {
        let runtime = SimulatedAudioRuntime()
        let frames = 256

        let sourceID = SourceID()
        let destID = DestinationID()
        let busID = BusID()

        let sNodeID = NodeID(rawValue: sourceID.rawValue)
        let bNodeID = NodeID(rawValue: busID.rawValue)
        let dNodeID = NodeID(rawValue: destID.rawValue)

        let nodes: [NodeID: GraphNode] = [
            sNodeID: .source(SourceNode(id: sourceID, displayName: "Microphone")),
            bNodeID: .bus(BusNode(id: busID, displayName: "Vocal Submix", channelCount: 2, gain: 0.5)),
            dNodeID: .destination(DestinationNode(id: destID, displayName: "Main Speakers"))
        ]

        let connections: [DAGConnection] = [
            DAGConnection(sourceNodeID: sNodeID, destinationNodeID: bNodeID, gain: 1.0),
            DAGConnection(sourceNodeID: bNodeID, destinationNodeID: dNodeID, gain: 1.0)
        ]

        let plan = ExecutionPlan(
            id: ExecutionPlanID(),
            revision: StateRevision(rawValue: 1),
            routes: [],
            sourceBindings: [SourceBinding(sourceID: sourceID, processObjectID: 777)],
            destinationBindings: [DestinationBinding(destinationID: destID, deviceUID: "speakers-uid")],
            nodes: nodes,
            connections: connections,
            executionOrder: [sNodeID, bNodeID, dNodeID]
        )

        let input = DeterministicSignalGenerator.sine(channels: 2, frames: frames, frequency: 440.0, sampleRate: 48000.0, amplitude: 0.8)
        await runtime.setSourceBuffer(sourceID: sourceID, buffer: input)

        try await runtime.apply(plan)
        let rendered = try await runtime.tick(frameCount: frames)

        let output = try #require(rendered[destID])
        #expect(output.frameCount == frames)
        // Gain applied: 0.8 * 0.5 = 0.4 peak
        #expect(abs(output.peak() - 0.4) < 0.02)
        #expect(!output.isSilent())

        let meter = try #require(await runtime.destinationMeter(for: destID))
        #expect(meter.framesProcessed == UInt64(frames))
        #expect(abs(meter.peakLinear - 0.4) < 0.02)
    }
}
