import Testing
import Foundation
import AudioRouterCore
import AudioRouterDiagnostics
@testable import AudioRouterAudio

@Suite("Phase 2 Master Acceptance Gate Tests")
struct Phase2AcceptanceGateTests {

    // MARK: - Exit Criterion 1: Sample-Level Signal Behavior Verification

    @Test("Criterion 1: All Core Signal Behavior is Sample-Level Tested (Signal Math & DSP)")
    func testCriterion1_SampleAccurateSignalMath() throws {
        let renderer = DeterministicAudioRenderer()
        let srcID = SourceID()
        let dstID = DestinationID()

        // 1. Analytical Sine Generation & Power
        let sine = DeterministicSignalGenerator.sine(channels: 2, frames: 1024, frequency: 1000.0, sampleRate: 48000.0, amplitude: 1.0)
        #expect(abs(sine.peak() - 1.0) < 1e-4)
        #expect(abs(sine.rms() - 0.7071) < 1e-3)

        // 2. Dirac Delta Unit Impulse
        let impulse = DeterministicSignalGenerator.impulse(atFrame: 128, totalFrames: 512, channels: 2)
        #expect(impulse.channels[0][128] == 1.0)
        #expect(impulse.channels[0][127] == 0.0)
        #expect(impulse.channels[0][129] == 0.0)

        // 3. Bit-Identical Seeded Pseudo-Random Noise
        let noiseA = DeterministicSignalGenerator.noise(channels: 2, frames: 256, seed: 0xCAFEBABE)
        let noiseB = DeterministicSignalGenerator.noise(channels: 2, frames: 256, seed: 0xCAFEBABE)
        #expect(noiseA.channels == noiseB.channels)

        // 4. Multichannel Orthogonal Pattern
        let multiPattern = DeterministicSignalGenerator.multichannelPattern(channels: 4, frames: 256, baseFrequency: 200.0)
        #expect(multiPattern.channelCount == 4)
        #expect(multiPattern.channels[0] != multiPattern.channels[1])

        // 5. Gain Scaling & Decibel Mapping (0 dB, -6.02 dB, +6.02 dB, -inf dB)
        let unityRoute = Route(sourceID: srcID, destinationID: dstID, gain: 1.0)
        let outUnity = try renderer.render(routes: [unityRoute], sources: [srcID: sine], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(outUnity?.channels == sine.channels)

        let halfRoute = Route(sourceID: srcID, destinationID: dstID, gain: 0.5)
        let outHalf = try renderer.render(routes: [halfRoute], sources: [srcID: sine], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(abs((outHalf?.rms() ?? 0) - (sine.rms() * 0.5)) < 1e-4)

        let doubleRoute = Route(sourceID: srcID, destinationID: dstID, gain: 2.0)
        let outDouble = try renderer.render(routes: [doubleRoute], sources: [srcID: sine], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(abs((outDouble?.rms() ?? 0) - (sine.rms() * 2.0)) < 1e-4)

        let silentRoute = Route(sourceID: srcID, destinationID: dstID, gain: 0.0)
        let outSilent = try renderer.render(routes: [silentRoute], sources: [srcID: sine], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(outSilent?.isSilent() == true)

        // 6. Mute Suppression (bit-exact zeroes regardless of gain)
        let mutedRoute = Route(sourceID: srcID, destinationID: dstID, gain: 2.0, isMuted: true)
        let outMuted = try renderer.render(routes: [mutedRoute], sources: [srcID: sine], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(outMuted?.isSilent() == true)

        // 7. Linear Pan Law (Hard Left, Center, Hard Right)
        let monoImpulse = DeterministicAudioBuffer(channels: [[1.0], [1.0]])
        let routeLeft = Route(sourceID: srcID, destinationID: dstID, balance: -1.0)
        let outLeft = try renderer.render(routes: [routeLeft], sources: [srcID: monoImpulse], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(outLeft?.channels[0][0] == 1.0)
        #expect(outLeft?.channels[1][0] == 0.0)

        let routeRight = Route(sourceID: srcID, destinationID: dstID, balance: 1.0)
        let outRight = try renderer.render(routes: [routeRight], sources: [srcID: monoImpulse], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(outRight?.channels[0][0] == 0.0)
        #expect(outRight?.channels[1][0] == 1.0)

        // 8. Channel Remapping Presets (Swap, Mono-to-Stereo, 5.1 Downmix)
        let stereoBuf = DeterministicAudioBuffer(channels: [[0.2], [0.8]])
        let routeSwap = Route(sourceID: srcID, destinationID: dstID, channelMapping: .channelSwap)
        let outSwap = try renderer.render(routes: [routeSwap], sources: [srcID: stereoBuf], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(outSwap?.channels[0] == stereoBuf.channels[1])
        #expect(outSwap?.channels[1] == stereoBuf.channels[0])

        var surroundBuf = DeterministicAudioBuffer.zero(channels: 6, frames: 1)
        surroundBuf.channels[2][0] = 1.0 // Center impulse
        let routeSurround = Route(sourceID: srcID, destinationID: dstID, channelMapping: .surround51ToStereo)
        let outSurround = try renderer.render(routes: [routeSurround], sources: [srcID: surroundBuf], destinationChannelCounts: [dstID: 2])[dstID]
        #expect(abs((outSurround?.channels[0][0] ?? 0) - 0.7071) < 1e-4)
        #expect(abs((outSurround?.channels[1][0] ?? 0) - 0.7071) < 1e-4)

        // 9. Anti-Clipping Limiter & Headroom Protection (Soft-knee clamping <= 1.0)
        let toneA = DeterministicSignalGenerator.sine(channels: 2, frames: 256, frequency: 440.0, sampleRate: 48000.0, amplitude: 0.8)
        let toneB = DeterministicSignalGenerator.sine(channels: 2, frames: 256, frequency: 440.0, sampleRate: 48000.0, amplitude: 0.8)
        let summingRoutes = [Route(sourceID: SourceID(), destinationID: dstID), Route(sourceID: SourceID(), destinationID: dstID)]
        let limitedOut = try renderer.render(
            routes: summingRoutes,
            sources: [summingRoutes[0].sourceID: toneA, summingRoutes[1].sourceID: toneB],
            destinationChannelCounts: [dstID: 2],
            isLimiterEnabled: true
        )[dstID]
        #expect(limitedOut?.peak() ?? 2.0 <= 1.0)
        #expect(limitedOut?.peak() ?? 0.0 >= 0.95)

        // 10. Sample Rate Conversion (44.1 kHz -> 48.0 kHz Pitch Preservation)
        let rateSine = DeterministicSignalGenerator.sine(channels: 2, frames: 4410, frequency: 440.0, sampleRate: 44100.0, amplitude: 0.8)
        let resampledOut = try renderer.render(
            routes: [Route(sourceID: srcID, destinationID: dstID)],
            sources: [srcID: rateSine],
            destinationChannelCounts: [dstID: 2],
            sourceFormats: [srcID: AudioFormatDescriptor(sampleRate: 44100.0, channelCount: 2)],
            destinationFormats: [dstID: AudioFormatDescriptor(sampleRate: 48000.0, channelCount: 2)]
        )[dstID]
        let fft = SpectralAnalyzer.analyze(samples: resampledOut?.channels[0] ?? [], sampleRate: 48000.0, fftSize: 4096)
        #expect(fft.hasPeak(near: 440.0, toleranceHz: 15.0))
    }

    // MARK: - Exit Criterion 2: Multi-Topology Matrix Verification

    @Test("Criterion 2: Multi-Topology Routing Matrix (1→1, 1→N, N→1, M×N, and Route Isolation)")
    func testCriterion2_MultiTopologyMatrixVerification() async throws {
        let env = SimulatedAudioEnvironment()

        let devX = DeviceRecord(uid: "DeviceX", objectID: 101, name: "Device X", outputChannelCount: 2, isAlive: true)
        let devY = DeviceRecord(uid: "DeviceY", objectID: 102, name: "Device Y", outputChannelCount: 2, isAlive: true)
        let devZ = DeviceRecord(uid: "DeviceZ", objectID: 103, name: "Device Z", outputChannelCount: 2, isAlive: true)

        env.devices.attachDevice(devX)
        env.devices.attachDevice(devY)
        env.devices.attachDevice(devZ)

        env.processes.launchApplication(bundleID: "com.app.1", displayName: "App 1", pid: 1, objectID: 11)
        env.processes.launchApplication(bundleID: "com.app.2", displayName: "App 2", pid: 2, objectID: 12)
        env.processes.launchApplication(bundleID: "com.app.3", displayName: "App 3", pid: 3, objectID: 13)

        let src1 = SourceID()
        let src2 = SourceID()
        let src3 = SourceID()

        let dstX = DestinationID()
        let dstY = DestinationID()
        let dstZ = DestinationID()

        let sig1 = DeterministicSignalGenerator.sine(frequency: 440.0, sampleRate: 48000.0, durationSeconds: 0.1, amplitude: 0.4)
        let sig2 = DeterministicSignalGenerator.sine(frequency: 880.0, sampleRate: 48000.0, durationSeconds: 0.1, amplitude: 0.3)
        let sig3 = DeterministicSignalGenerator.sine(frequency: 1760.0, sampleRate: 48000.0, durationSeconds: 0.1, amplitude: 0.3)

        await env.runtime.setSourceBuffer(sourceID: src1, buffer: sig1)
        await env.runtime.setSourceBuffer(sourceID: src2, buffer: sig2)
        await env.runtime.setSourceBuffer(sourceID: src3, buffer: sig3)

        // Topology:
        // 1. 1->N Fan-Out: Source 1 feeds Device X (1.0) and Device Y (0.5)
        // 2. N->1 Fan-In Summing: Device X receives Source 1 (1.0) + Source 2 (1.0)
        // 3. M×N Crossbar: Source 3 feeds Device Y (1.0) and Device Z (1.0)
        let plan = ExecutionPlan(
            routes: [
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 11, outputDevice: devX, configuration: RouteConfiguration(gain: 1.0)),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 12, outputDevice: devX, configuration: RouteConfiguration(gain: 1.0)),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 11, outputDevice: devY, configuration: RouteConfiguration(gain: 0.5)),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 13, outputDevice: devY, configuration: RouteConfiguration(gain: 1.0)),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 13, outputDevice: devZ, configuration: RouteConfiguration(gain: 1.0))
            ],
            sourceBindings: [
                SourceBinding(sourceID: src1, processObjectID: 11),
                SourceBinding(sourceID: src2, processObjectID: 12),
                SourceBinding(sourceID: src3, processObjectID: 13)
            ],
            destinationBindings: [
                DestinationBinding(destinationID: dstX, deviceUID: devX.uid.rawValue),
                DestinationBinding(destinationID: dstY, deviceUID: devY.uid.rawValue),
                DestinationBinding(destinationID: dstZ, deviceUID: devZ.uid.rawValue)
            ]
        )

        try await env.runtime.apply(plan)
        try await env.runtime.tick(frameCount: 512)

        let outX = await env.runtime.capturedOutput(for: dstX)
        let outY = await env.runtime.capturedOutput(for: dstY)
        let outZ = await env.runtime.capturedOutput(for: dstZ)

        // Verify Device X = 1.0 * Sig1 + 1.0 * Sig2 (N->1 Summing)
        for f in 0..<512 {
            let expectedX = 1.0 * sig1.channels[0][f] + 1.0 * sig2.channels[0][f]
            #expect(abs((outX?.channels[0][f] ?? 0) - expectedX) < 1e-5)
        }

        // Verify Device Y = 0.5 * Sig1 + 1.0 * Sig3 (1->N Fan-out & M×N crossbar)
        for f in 0..<512 {
            let expectedY = 0.5 * sig1.channels[0][f] + 1.0 * sig3.channels[0][f]
            #expect(abs((outY?.channels[0][f] ?? 0) - expectedY) < 1e-5)
        }

        // Verify Device Z = 1.0 * Sig3
        for f in 0..<512 {
            let expectedZ = 1.0 * sig3.channels[0][f]
            #expect(abs((outZ?.channels[0][f] ?? 0) - expectedZ) < 1e-5)
        }
    }

    // MARK: - Exit Criterion 3: Zero Platform / Hardware / Permission Dependency

    @Test("Criterion 3: Zero Core Audio, HAL, or System Permission Dependency (Pure Headless CI)")
    func testCriterion3_ZeroHardwareHeadlessExecution() async throws {
        // Complete desktop environment driven entirely in-memory
        let env = SimulatedAudioEnvironment.standardDesktop()
        let engine = env.makeEngine()

        await engine.start()
        let initialSnap = await engine.snapshot()

        #expect(!initialSnap.sources.isEmpty)
        #expect(!initialSnap.destinations.isEmpty)

        let music = try #require(initialSnap.sources.first(where: { $0.displayName == "Music" }))
        let speakers = try #require(initialSnap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        // Create and start route with zero hardware dependencies
        try await engine.send(.createRoute(CreateRouteCommand(
            sourceID: music.id,
            destinationID: speakers.id,
            gain: 1.0,
            balance: 0.0,
            enabled: true,
            channelMapping: .stereoDirect
        )))

        let activeSnap = await engine.snapshot()
        let route = try #require(activeSnap.routes.first)
        #expect(route.actualState == .running)
        #expect(route.backend == .simulated)
        #expect(route.failureReason == nil)

        // Advance simulation and assert meter reading stream is live on the simulated executor
        let exec = await env.runtime.executor(for: route.id) as? SimulatedRouteExecutor
        let execNonNull = try #require(exec)
        let meterStream = await execNonNull.observeMetering()
        var iterator = meterStream.makeAsyncIterator()

        try await env.runtime.tick(frameCount: 512)
        let meterReading = await iterator.next()
        #expect(meterReading != nil)
        #expect(meterReading?.framesProcessed == 512)

        // Teardown cleanly
        await engine.stop()
    }

    // MARK: - Exit Criterion 4: Explicit Deterministic Failure Injection & Rollback

    @Test("Criterion 4: Systematic Failure Injection & Atomic Rollback (Explicit Failure Reason Assertion)")
    func testCriterion4_SystematicFailureInjectionAndRollback() async throws {
        let env = SimulatedAudioEnvironment.standardDesktop()
        let engine = env.makeEngine()
        await engine.start()

        let snap = await engine.snapshot()
        let music = try #require(snap.sources.first(where: { $0.displayName == "Music" }))
        let speakers = try #require(snap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))

        // 1. Injected Runtime Apply Failure Triggers Atomic Rollback
        await env.failures.inject(.runtimeApply(planID: nil), error: .executionFailed("Simulated audio engine failure"))
        await env.runtime.setFailureMode(.failApply(message: "Simulated audio engine failure"))

        do {
            try await engine.send(.createRoute(CreateRouteCommand(
                sourceID: music.id,
                destinationID: speakers.id,
                gain: 1.0
            )))
            #expect(Bool(false), "Engine send must throw when runtime fails")
        } catch {
            #expect(error is AudioRouterError)
        }

        // Assert state rolled back cleanly
        let rolledBackSnap = await engine.snapshot()
        #expect(rolledBackSnap.routes.isEmpty, "Failed route creation must not commit to canonical graph")

        // 2. Injected Tap Creation Failure
        await env.failures.clearAll()
        await env.runtime.setFailureMode(.none)
        await env.failures.inject(.tapCreation(processObjectID: 201), error: .tapCreationFailed(-1))

        do {
            _ = try await env.captures.createTap(processObjectID: 201, name: "TestTap", muteSource: true)
            #expect(Bool(false), "Capture provider must throw injected tap error")
        } catch {
            #expect(error is AudioRouterError)
            let didTrigger = await env.failures.didTrigger(.tapCreation(processObjectID: 201))
            #expect(didTrigger)
        }

        // 3. Injected Resource Exhaustion
        await env.failures.inject(.resourceExhaustion(limitType: .maxProcessTaps), error: .platformFailure("Max process taps limit reached"))
        let exhaustionErr = await env.failures.shouldFail(.resourceExhaustion(limitType: .maxProcessTaps))
        #expect(exhaustionErr != nil)

        await engine.stop()
    }

    // MARK: - Exit Criterion 5: Teardown Cleanliness & Zero Resource Leaks

    @Test("Criterion 5: Teardown Cleanliness & Zero Resource Leaks across Lifecycle Churn")
    func testCriterion5_LeakFreeTeardownAndLifecycle() async throws {
        let env = SimulatedAudioEnvironment.standardDesktop()
        let engine = env.makeEngine()
        await engine.start()

        let snap = await engine.snapshot()
        let music = try #require(snap.sources.first(where: { $0.displayName == "Music" }))
        let safari = try #require(snap.sources.first(where: { $0.displayName == "Safari" }))
        let speakers = try #require(snap.destinations.first(where: { $0.displayName == "MacBook Speakers" }))
        let headphones = try #require(snap.destinations.first(where: { $0.displayName == "External Headphones" }))

        // Create 2 concurrent routes
        try await engine.send(.createRoute(CreateRouteCommand(sourceID: music.id, destinationID: speakers.id)))
        try await engine.send(.createRoute(CreateRouteCommand(sourceID: safari.id, destinationID: headphones.id)))

        #expect(await engine.snapshot().routes.count == 2)
        #expect(await env.runtime.activeExecutorCount == 2)

        // Advance simulation
        try await env.runtime.tick(durationSeconds: 0.05)

        // Delete all routes
        for route in await engine.snapshot().routes {
            try await engine.send(.deleteRoute(DeleteRouteCommand(routeID: route.id)))
        }

        let cleanSnap = await engine.snapshot()
        #expect(cleanSnap.routes.isEmpty)

        // Assert zero resource leaks
        #expect(await env.runtime.activeExecutorCount == 0, "No dangling executors must remain")
        #expect(env.captures.activeTapCount == 0, "No active taps must leak")

        await engine.stop()
    }

    // MARK: - Exit Criterion 6: Deep Audit Remediation Full Verification (P2-001 to P2-008)

    @Test("Criterion 6: Complete Phase 2 Deep Audit Remediation (P2-001 through P2-008 Certification)")
    func testCriterion6_DeepAuditRemediationCertification() async throws {
        // P2-001 & P2-002: Format propagation & clock domain preservation
        let srcFmt = AudioFormatDescriptor(sampleRate: 44100.0, channelCount: 2, clockDomain: 1)
        let dstFmt = AudioFormatDescriptor(sampleRate: 48000.0, channelCount: 2, clockDomain: 2)
        let dev = DeviceRecord(uid: "CertDev", objectID: 501, nominalSampleRate: 48000.0, outputChannelCount: 2, bufferFrameSize: 256, clockDomain: 2)
        let spec = RouteExecutionSpec(
            routeID: RouteID(),
            processObjectID: 999,
            outputDevice: dev,
            sourceFormat: srcFmt,
            destinationFormat: dstFmt,
            processingFormat: dstFmt,
            configuration: RouteConfiguration(gain: 1.2)
        )
        #expect(spec.sourceFormat.sampleRate == 44100.0)
        #expect(spec.destinationFormat.sampleRate == 48000.0)
        #expect(spec.sourceFormat.hasDifferingClockDomain(from: spec.destinationFormat))

        // P2-003: Failure injector compilation interception & resource limits
        let injector = SimulationFailureInjector()
        let pID = SourceID()
        let dID = DestinationID()
        await injector.inject(.formatNegotiation(sourceID: pID, destinationID: dID), error: .compilationFailed("Injected"))
        let compErr = await injector.shouldFailFormatNegotiation(sourceID: pID, destinationID: dID)
        #expect(compErr != nil)

        // P2-004: DAG Evaluator with intermediate nodes
        let evaluator = DeterministicGraphEvaluator()
        let nSrc = NodeID()
        let nBus = NodeID()
        let nDst = NodeID()
        let dagNodes: [NodeID: GraphNode] = [
            nSrc: .source(SourceNode(id: SourceID(rawValue: nSrc.rawValue), displayName: "S")),
            nBus: .bus(BusNode(id: BusID(rawValue: nBus.rawValue), displayName: "B", channelCount: 2, gain: 0.5)),
            nDst: .destination(DestinationNode(id: DestinationID(rawValue: nDst.rawValue), displayName: "D"))
        ]
        let dagConns = [
            DAGConnection(sourceNodeID: nSrc, destinationNodeID: nBus),
            DAGConnection(sourceNodeID: nBus, destinationNodeID: nDst)
        ]
        let testSig = DeterministicSignalGenerator.sine(channels: 2, frames: 64, frequency: 440.0, sampleRate: 48000.0, amplitude: 0.8)
        let dagRes = try evaluator.evaluate(nodes: dagNodes, connections: dagConns, sourceInputs: [nSrc: testSig], frameCount: 64)
        #expect(dagRes.executionOrder == [nSrc, nBus, nDst])
        #expect(abs((dagRes.output(for: nDst)?.peak() ?? 0) - 0.4) < 0.01)

        // P2-005: Channel layout taxonomy and standard downmix
        let layout51 = ChannelLayoutDescriptor.surround5_1
        let layoutStereo = ChannelLayoutDescriptor.stereo
        #expect(layout51.channelCount == 6)
        #expect(layoutStereo.channelCount == 2)
        let downmixMap = ChannelMapping.standardMapping(from: layout51, to: layoutStereo)
        #expect(downmixMap.isValid(inputCount: 6, outputCount: 2))

        // P2-006: Output safety policy & dual-stage metering
        let overdriven = DeterministicAudioBuffer(channels: [[2.0, -2.0], [2.0, -2.0]])
        let safeBuf = overdriven.applyingSafetyPolicy(.limiter)
        #expect(safeBuf.peak() <= 1.0)
        #expect(!safeBuf.isClipping())

        // P2-007: Endpoint buffer scheduling with disparate quanta
        let runtime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 512)
        let plan = ExecutionPlan(
            routes: [spec],
            sourceBindings: [SourceBinding(sourceID: pID, processObjectID: 999)],
            destinationBindings: [DestinationBinding(destinationID: dID, deviceUID: dev.uid.rawValue)]
        )
        await runtime.setSourceBuffer(sourceID: pID, buffer: testSig)
        try await runtime.apply(plan)
        #expect(await runtime.schedulingQuantum(for: dID) == 256)
        _ = try await runtime.tick(frameCount: 512)
        #expect(await runtime.quantumCyclesExecuted(for: dID) == 2)

        // P2-008: Resampler quality contract
        let contract = ResamplerQualityContract.current
        #expect(contract.qualityClass == .linearReference)
        #expect(contract.supportedRatios.contains(1.0))
    }
}
