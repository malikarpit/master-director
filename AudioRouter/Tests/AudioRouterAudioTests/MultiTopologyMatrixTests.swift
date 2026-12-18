import Testing
import Foundation
import AudioRouterCore
import AudioRouterDiagnostics
@testable import AudioRouterAudio

@Suite("Multi-Topology Matrix & Routing Tests")
struct MultiTopologyMatrixTests {

    // MARK: - 1-to-1 Direct Bit-Exact Tests

    @Test("1→1 Direct Routing: Bit-exact reproduction of sine wave without distortion")
    func testOneToOneDirectSine() async throws {
        let env = SimulatedAudioEnvironment()
        let speaker = DeviceRecord(
            uid: "SpeakerUID",
            objectID: 101,
            name: "Speakers",
            manufacturer: "Apple",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            isAlive: true
        )
        env.devices.attachDevice(speaker)
        env.processes.launchApplication(bundleID: "com.apple.Music", displayName: "Music", pid: 1001, objectID: 501)

        let sourceID = SourceID()
        let destID = DestinationID()
        let routeID = RouteID()

        let sine = DeterministicSignalGenerator.sine(frequency: 440.0, sampleRate: 48000.0, durationSeconds: 0.1, amplitude: 1.0)
        await env.runtime.setSourceBuffer(sourceID: sourceID, buffer: sine)

        let plan = ExecutionPlan(
            routes: [
                RouteExecutionSpec(
                    routeID: routeID,
                    processObjectID: 501,
                    outputDevice: speaker,
                    sourceFormat: .standardProcessing,
                    configuration: RouteConfiguration(gain: 1.0, isMuted: false, pan: 0.0)
                )
            ],
            sourceBindings: [SourceBinding(sourceID: sourceID, processObjectID: 501)],
            destinationBindings: [DestinationBinding(destinationID: destID, deviceUID: speaker.uid.rawValue)],
            safetyPolicy: .passthrough
        )

        try await env.runtime.apply(plan)
        try await env.runtime.tick(frameCount: 512)

        guard let output = await env.runtime.capturedOutput(for: destID) else {
            Issue.record("Expected captured output at destination")
            return
        }

        #expect(output.channelCount == 2)
        #expect(output.frameCount == 512)

        let expectedSub = sine.subBuffer(from: 0, frameCount: 512)
        for c in 0..<2 {
            for f in 0..<512 {
                #expect(abs(output.channels[c][f] - expectedSub.channels[c][f]) < 1e-6)
            }
        }
        #expect(abs(output.peak() - 1.0) < 1e-4)
    }

    @Test("1→1 Direct Routing: Preserves discrete impulses and seeded noise identically")
    func testOneToOneImpulseAndNoise() async throws {
        let env = SimulatedAudioEnvironment()
        let speaker = DeviceRecord(
            uid: "SpeakerUID",
            objectID: 101,
            name: "Speakers",
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            isAlive: true
        )
        env.devices.attachDevice(speaker)
        env.processes.launchApplication(bundleID: "com.apple.QuickTime", displayName: "QuickTime", pid: 1002, objectID: 502)

        let sourceID = SourceID()
        let destID = DestinationID()
        let routeID = RouteID()

        // 1. Impulse at frame 42
        let impulse = DeterministicSignalGenerator.impulse(atFrame: 42, totalFrames: 256, channels: 2)
        await env.runtime.setSourceBuffer(sourceID: sourceID, buffer: impulse)

        let plan = ExecutionPlan(
            routes: [
                RouteExecutionSpec(
                    routeID: routeID,
                    processObjectID: 502,
                    outputDevice: speaker,
                    sourceFormat: .standardProcessing,
                    configuration: RouteConfiguration(gain: 1.0)
                )
            ],
            sourceBindings: [SourceBinding(sourceID: sourceID, processObjectID: 502)],
            destinationBindings: [DestinationBinding(destinationID: destID, deviceUID: speaker.uid.rawValue)],
            safetyPolicy: .passthrough
        )

        try await env.runtime.apply(plan)
        try await env.runtime.tick(frameCount: 256)

        var captured = await env.runtime.capturedOutput(for: destID)
        #expect(captured?.channels[0][42] == 1.0)
        #expect(captured?.channels[1][42] == 1.0)
        #expect(captured?.channels[0][41] == 0.0)
        #expect(captured?.channels[0][43] == 0.0)

        // 2. Seeded noise
        await env.runtime.stopAll()
        await env.runtime.clearCapturedOutputs()

        let noise = DeterministicSignalGenerator.seededNoise(seed: 12345, frames: 256, channels: 2)
        await env.runtime.setSourceBuffer(sourceID: sourceID, buffer: noise)
        try await env.runtime.apply(plan)
        try await env.runtime.tick(frameCount: 256)

        captured = await env.runtime.capturedOutput(for: destID)
        #expect(captured?.channels == noise.channels)
    }

    // MARK: - 1-to-Many Fan-Out Tests

    @Test("1→N Fan-Out: Single source routed to multiple destinations with parameter isolation")
    func testOneToManyFanOutWithIsolation() async throws {
        let env = SimulatedAudioEnvironment()

        let devSpeakers = DeviceRecord(uid: "Speakers", objectID: 101, name: "Speakers", outputChannelCount: 2, isAlive: true)
        let devHeadphones = DeviceRecord(uid: "Headphones", objectID: 102, name: "Headphones", outputChannelCount: 2, isAlive: true)
        let devHDMI = DeviceRecord(uid: "HDMI", objectID: 103, name: "HDMI", outputChannelCount: 2, isAlive: true)

        env.devices.attachDevice(devSpeakers)
        env.devices.attachDevice(devHeadphones)
        env.devices.attachDevice(devHDMI)
        env.processes.launchApplication(bundleID: "com.apple.Music", displayName: "Music", pid: 1001, objectID: 501)

        let sourceID = SourceID()
        let destSpeakersID = DestinationID()
        let destHeadphonesID = DestinationID()
        let destHDMIID = DestinationID()

        let rSpeakers = RouteID()
        let rHeadphones = RouteID()
        let rHDMI = RouteID()

        let sine = DeterministicSignalGenerator.sine(frequency: 1000.0, sampleRate: 48000.0, durationSeconds: 0.1, amplitude: 1.0)
        await env.runtime.setSourceBuffer(sourceID: sourceID, buffer: sine)

        let plan = ExecutionPlan(
            routes: [
                // Route 1 -> Speakers: Gain 1.0, Pan 0.0, Unmuted
                RouteExecutionSpec(
                    routeID: rSpeakers,
                    processObjectID: 501,
                    outputDevice: devSpeakers,
                    configuration: RouteConfiguration(gain: 1.0, isMuted: false, pan: 0.0)
                ),
                // Route 2 -> Headphones: Gain 0.5, Pan -1.0 (hard left), Unmuted
                RouteExecutionSpec(
                    routeID: rHeadphones,
                    processObjectID: 501,
                    outputDevice: devHeadphones,
                    configuration: RouteConfiguration(gain: 0.5, isMuted: false, pan: -1.0)
                ),
                // Route 3 -> HDMI: Gain 1.0, Muted
                RouteExecutionSpec(
                    routeID: rHDMI,
                    processObjectID: 501,
                    outputDevice: devHDMI,
                    configuration: RouteConfiguration(gain: 1.0, isMuted: true)
                )
            ],
            sourceBindings: [SourceBinding(sourceID: sourceID, processObjectID: 501)],
            destinationBindings: [
                DestinationBinding(destinationID: destSpeakersID, deviceUID: devSpeakers.uid.rawValue),
                DestinationBinding(destinationID: destHeadphonesID, deviceUID: devHeadphones.uid.rawValue),
                DestinationBinding(destinationID: destHDMIID, deviceUID: devHDMI.uid.rawValue)
            ],
            safetyPolicy: .passthrough
        )

        try await env.runtime.apply(plan)
        try await env.runtime.tick(frameCount: 512)

        let outSpeakers = await env.runtime.capturedOutput(for: destSpeakersID)
        let outHeadphones = await env.runtime.capturedOutput(for: destHeadphonesID)
        let outHDMI = await env.runtime.capturedOutput(for: destHDMIID)

        // Speakers: full peak ~ 1.0 on both L and R
        #expect(abs((outSpeakers?.peak(channel: 0) ?? 0) - 1.0) < 1e-4)
        #expect(abs((outSpeakers?.peak(channel: 1) ?? 0) - 1.0) < 1e-4)

        // Headphones: hard left -> L = 0.5, R = 0.0
        #expect(abs((outHeadphones?.peak(channel: 0) ?? 0) - 0.5) < 1e-4)
        #expect((outHeadphones?.peak(channel: 1) ?? 0) < 1e-6)

        // HDMI: muted -> bit-exact silence
        #expect(outHDMI?.isSilent() == true)
    }

    // MARK: - Many-to-1 Fan-In Summing & Superposition Tests

    @Test("N→1 Fan-In Summing: Mathematical linear superposition across 3 sources")
    func testManyToOneSummingSuperposition() async throws {
        let env = SimulatedAudioEnvironment()
        let speaker = DeviceRecord(uid: "SpeakerUID", objectID: 101, name: "Speakers", outputChannelCount: 2, isAlive: true)
        env.devices.attachDevice(speaker)

        env.processes.launchApplication(bundleID: "com.spotify.client", displayName: "Spotify", pid: 101, objectID: 201)
        env.processes.launchApplication(bundleID: "com.apple.Safari", displayName: "Safari", pid: 102, objectID: 202)
        env.processes.launchApplication(bundleID: "com.discord.Discord", displayName: "Discord", pid: 103, objectID: 203)

        let srcSpotify = SourceID()
        let srcSafari = SourceID()
        let srcDiscord = SourceID()
        let destID = DestinationID()

        // Three distinct frequency tones
        let toneA = DeterministicSignalGenerator.sine(frequency: 440.0, sampleRate: 48000.0, durationSeconds: 0.1, amplitude: 0.3)
        let toneB = DeterministicSignalGenerator.sine(frequency: 880.0, sampleRate: 48000.0, durationSeconds: 0.1, amplitude: 0.3)
        let toneC = DeterministicSignalGenerator.sine(frequency: 1760.0, sampleRate: 48000.0, durationSeconds: 0.1, amplitude: 0.3)

        await env.runtime.setSourceBuffer(sourceID: srcSpotify, buffer: toneA)
        await env.runtime.setSourceBuffer(sourceID: srcSafari, buffer: toneB)
        await env.runtime.setSourceBuffer(sourceID: srcDiscord, buffer: toneC)

        let plan = ExecutionPlan(
            routes: [
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 201, outputDevice: speaker, configuration: RouteConfiguration(gain: 1.0)),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 202, outputDevice: speaker, configuration: RouteConfiguration(gain: 1.0)),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 203, outputDevice: speaker, configuration: RouteConfiguration(gain: 1.0))
            ],
            sourceBindings: [
                SourceBinding(sourceID: srcSpotify, processObjectID: 201),
                SourceBinding(sourceID: srcSafari, processObjectID: 202),
                SourceBinding(sourceID: srcDiscord, processObjectID: 203)
            ],
            destinationBindings: [DestinationBinding(destinationID: destID, deviceUID: speaker.uid.rawValue)]
        )

        try await env.runtime.apply(plan)
        try await env.runtime.tick(frameCount: 4096)

        guard let output = await env.runtime.capturedOutput(for: destID) else {
            Issue.record("Missing captured output")
            return
        }

        #expect(output.frameCount == 4096)

        // Mathematical superposition assertion: Out[n] == A[n] + B[n] + C[n]
        for f in 0..<4096 {
            let expectedL = toneA.channels[0][f] + toneB.channels[0][f] + toneC.channels[0][f]
            let expectedR = toneA.channels[1][f] + toneB.channels[1][f] + toneC.channels[1][f]
            #expect(abs(output.channels[0][f] - expectedL) < 1e-5)
            #expect(abs(output.channels[1][f] - expectedR) < 1e-5)
        }

        // Spectral Analysis: Verify all 3 harmonics are detected via Accelerate FFT
        let result = SpectralAnalyzer.analyze(samples: output.channels[0], sampleRate: 48000.0, fftSize: 4096)
        #expect(result.hasPeak(near: 440.0))
        #expect(result.hasPeak(near: 880.0))
        #expect(result.hasPeak(near: 1760.0))
    }

    @Test("N→1 Summing: Phase cancellation between signal and inverted copy yields total silence")
    func testManyToOnePhaseCancellation() async throws {
        let env = SimulatedAudioEnvironment()
        let speaker = DeviceRecord(uid: "SpeakerUID", objectID: 101, name: "Speakers", outputChannelCount: 2, isAlive: true)
        env.devices.attachDevice(speaker)

        env.processes.launchApplication(bundleID: "com.app.A", displayName: "App A", pid: 101, objectID: 201)
        env.processes.launchApplication(bundleID: "com.app.B", displayName: "App B", pid: 102, objectID: 202)

        let srcA = SourceID()
        let srcB = SourceID()
        let destID = DestinationID()

        let originalSignal = DeterministicSignalGenerator.sine(frequency: 440.0, sampleRate: 48000.0, durationSeconds: 0.1, amplitude: 0.8)
        let invertedSignal = originalSignal.inverted()

        await env.runtime.setSourceBuffer(sourceID: srcA, buffer: originalSignal)
        await env.runtime.setSourceBuffer(sourceID: srcB, buffer: invertedSignal)

        let plan = ExecutionPlan(
            routes: [
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 201, outputDevice: speaker, configuration: RouteConfiguration(gain: 1.0)),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 202, outputDevice: speaker, configuration: RouteConfiguration(gain: 1.0))
            ],
            sourceBindings: [
                SourceBinding(sourceID: srcA, processObjectID: 201),
                SourceBinding(sourceID: srcB, processObjectID: 202)
            ],
            destinationBindings: [DestinationBinding(destinationID: destID, deviceUID: speaker.uid.rawValue)]
        )

        try await env.runtime.apply(plan)
        try await env.runtime.tick(frameCount: 512)

        let output = await env.runtime.capturedOutput(for: destID)
        #expect(output != nil)
        #expect(output?.isSilent(threshold: 1e-6) == true)
        #expect((output?.rms() ?? 1.0) < 1e-6)
    }

    @Test("N→1 Summing: Preserves time-domain interleaved impulses across sources")
    func testManyToOneInterleavedImpulses() async throws {
        let env = SimulatedAudioEnvironment()
        let speaker = DeviceRecord(uid: "SpeakerUID", objectID: 101, name: "Speakers", outputChannelCount: 2, isAlive: true)
        env.devices.attachDevice(speaker)

        env.processes.launchApplication(bundleID: "com.app.1", displayName: "App 1", pid: 1, objectID: 11)
        env.processes.launchApplication(bundleID: "com.app.2", displayName: "App 2", pid: 2, objectID: 12)
        env.processes.launchApplication(bundleID: "com.app.3", displayName: "App 3", pid: 3, objectID: 13)

        let src1 = SourceID()
        let src2 = SourceID()
        let src3 = SourceID()
        let destID = DestinationID()

        // Impulses at frames 10, 50, 100
        await env.runtime.setSourceBuffer(sourceID: src1, buffer: DeterministicSignalGenerator.impulse(atFrame: 10, totalFrames: 256, channels: 2))
        await env.runtime.setSourceBuffer(sourceID: src2, buffer: DeterministicSignalGenerator.impulse(atFrame: 50, totalFrames: 256, channels: 2))
        await env.runtime.setSourceBuffer(sourceID: src3, buffer: DeterministicSignalGenerator.impulse(atFrame: 100, totalFrames: 256, channels: 2))

        let plan = ExecutionPlan(
            routes: [
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 11, outputDevice: speaker),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 12, outputDevice: speaker),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 13, outputDevice: speaker)
            ],
            sourceBindings: [
                SourceBinding(sourceID: src1, processObjectID: 11),
                SourceBinding(sourceID: src2, processObjectID: 12),
                SourceBinding(sourceID: src3, processObjectID: 13)
            ],
            destinationBindings: [DestinationBinding(destinationID: destID, deviceUID: speaker.uid.rawValue)],
            safetyPolicy: .passthrough
        )

        try await env.runtime.apply(plan)
        try await env.runtime.tick(frameCount: 256)

        let output = await env.runtime.capturedOutput(for: destID)
        #expect(output?.channels[0][10] == 1.0)
        #expect(output?.channels[0][50] == 1.0)
        #expect(output?.channels[0][100] == 1.0)
        #expect(output?.channels[0][0] == 0.0)
        #expect(output?.channels[0][25] == 0.0)
    }

    // MARK: - Many-to-Many Crossbar Matrix Tests

    @Test("M×N Crossbar Matrix: 3 sources routed to 3 destinations in an overlapping crossbar")
    func testManyToManyCrossbarMatrix() async throws {
        let env = SimulatedAudioEnvironment()

        let devX = DeviceRecord(uid: "DeviceX", objectID: 101, name: "Device X", outputChannelCount: 2, isAlive: true)
        let devY = DeviceRecord(uid: "DeviceY", objectID: 102, name: "Device Y", outputChannelCount: 2, isAlive: true)
        let devZ = DeviceRecord(uid: "DeviceZ", objectID: 103, name: "Device Z", outputChannelCount: 2, isAlive: true)

        env.devices.attachDevice(devX)
        env.devices.attachDevice(devY)
        env.devices.attachDevice(devZ)

        env.processes.launchApplication(bundleID: "com.src.A", displayName: "A", pid: 1, objectID: 21)
        env.processes.launchApplication(bundleID: "com.src.B", displayName: "B", pid: 2, objectID: 22)
        env.processes.launchApplication(bundleID: "com.src.C", displayName: "C", pid: 3, objectID: 23)

        let srcA = SourceID()
        let srcB = SourceID()
        let srcC = SourceID()

        let dstX = DestinationID()
        let dstY = DestinationID()
        let dstZ = DestinationID()

        let sigA = DeterministicSignalGenerator.sine(frequency: 200.0, sampleRate: 48000.0, durationSeconds: 0.1, amplitude: 0.5)
        let sigB = DeterministicSignalGenerator.sine(frequency: 400.0, sampleRate: 48000.0, durationSeconds: 0.1, amplitude: 0.4)
        let sigC = DeterministicSignalGenerator.sine(frequency: 600.0, sampleRate: 48000.0, durationSeconds: 0.1, amplitude: 0.3)

        await env.runtime.setSourceBuffer(sourceID: srcA, buffer: sigA)
        await env.runtime.setSourceBuffer(sourceID: srcB, buffer: sigB)
        await env.runtime.setSourceBuffer(sourceID: srcC, buffer: sigC)

        // Topology:
        // A -> X (0.5), A -> Y (0.5)
        // B -> Y (1.0), B -> Z (0.5)
        // C -> X (1.0), C -> Z (1.0)
        let plan = ExecutionPlan(
            routes: [
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 21, outputDevice: devX, configuration: RouteConfiguration(gain: 0.5)),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 21, outputDevice: devY, configuration: RouteConfiguration(gain: 0.5)),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 22, outputDevice: devY, configuration: RouteConfiguration(gain: 1.0)),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 22, outputDevice: devZ, configuration: RouteConfiguration(gain: 0.5)),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 23, outputDevice: devX, configuration: RouteConfiguration(gain: 1.0)),
                RouteExecutionSpec(routeID: RouteID(), processObjectID: 23, outputDevice: devZ, configuration: RouteConfiguration(gain: 1.0))
            ],
            sourceBindings: [
                SourceBinding(sourceID: srcA, processObjectID: 21),
                SourceBinding(sourceID: srcB, processObjectID: 22),
                SourceBinding(sourceID: srcC, processObjectID: 23)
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

        // Verify X = 0.5 A + 1.0 C
        for f in 0..<512 {
            let expectedX = 0.5 * sigA.channels[0][f] + 1.0 * sigC.channels[0][f]
            #expect(abs((outX?.channels[0][f] ?? 0) - expectedX) < 1e-5)
        }

        // Verify Y = 0.5 A + 1.0 B
        for f in 0..<512 {
            let expectedY = 0.5 * sigA.channels[0][f] + 1.0 * sigB.channels[0][f]
            #expect(abs((outY?.channels[0][f] ?? 0) - expectedY) < 1e-5)
        }

        // Verify Z = 0.5 B + 1.0 C
        for f in 0..<512 {
            let expectedZ = 0.5 * sigB.channels[0][f] + 1.0 * sigC.channels[0][f]
            #expect(abs((outZ?.channels[0][f] ?? 0) - expectedZ) < 1e-5)
        }
    }

    // MARK: - Dynamic Topology Mutation & Route Isolation

    @Test("Dynamic Mutations: Live graph update modifies rendering without reset or pipeline stalls")
    func testDynamicTopologyMutation() async throws {
        let env = SimulatedAudioEnvironment()
        let speaker = DeviceRecord(uid: "SpeakerUID", objectID: 101, name: "Speakers", outputChannelCount: 2, isAlive: true)
        env.devices.attachDevice(speaker)
        env.processes.launchApplication(bundleID: "com.app.A", displayName: "A", pid: 1, objectID: 10)
        env.processes.launchApplication(bundleID: "com.app.B", displayName: "B", pid: 2, objectID: 20)

        let srcA = SourceID()
        let srcB = SourceID()
        let dest = DestinationID()

        let sigA = DeterministicSignalGenerator.sine(frequency: 440.0, sampleRate: 48000.0, durationSeconds: 0.5, amplitude: 0.5)
        let sigB = DeterministicSignalGenerator.sine(frequency: 880.0, sampleRate: 48000.0, durationSeconds: 0.5, amplitude: 0.5)
        await env.runtime.setSourceBuffer(sourceID: srcA, buffer: sigA)
        await env.runtime.setSourceBuffer(sourceID: srcB, buffer: sigB)

        let routeAID = RouteID()
        let routeBID = RouteID()

        // 1. Initial plan: Only Route A active
        let plan1 = ExecutionPlan(
            routes: [
                RouteExecutionSpec(routeID: routeAID, processObjectID: 10, outputDevice: speaker, configuration: RouteConfiguration(gain: 1.0))
            ],
            sourceBindings: [
                SourceBinding(sourceID: srcA, processObjectID: 10),
                SourceBinding(sourceID: srcB, processObjectID: 20)
            ],
            destinationBindings: [DestinationBinding(destinationID: dest, deviceUID: speaker.uid.rawValue)]
        )

        try await env.runtime.apply(plan1)
        let tick1 = try await env.runtime.tick(frameCount: 512)

        // Tick 1 output should only contain Source A
        #expect(abs((tick1[dest]?.rms() ?? 0) - (sigA.subBuffer(from: 0, frameCount: 512).rms())) < 1e-4)

        // 2. Dynamic Update: Add Route B to the same destination
        let plan2 = ExecutionPlan(
            routes: [
                RouteExecutionSpec(routeID: routeAID, processObjectID: 10, outputDevice: speaker, configuration: RouteConfiguration(gain: 1.0)),
                RouteExecutionSpec(routeID: routeBID, processObjectID: 20, outputDevice: speaker, configuration: RouteConfiguration(gain: 1.0))
            ],
            sourceBindings: [
                SourceBinding(sourceID: srcA, processObjectID: 10),
                SourceBinding(sourceID: srcB, processObjectID: 20)
            ],
            destinationBindings: [DestinationBinding(destinationID: dest, deviceUID: speaker.uid.rawValue)]
        )

        try await env.runtime.apply(plan2)
        let tick2 = try await env.runtime.tick(frameCount: 512)

        // Tick 2 output should be the sum of A + B at frame offset 512
        let subA = sigA.subBuffer(from: 512, frameCount: 512)
        let subB = sigB.subBuffer(from: 512, frameCount: 512)
        for f in 0..<512 {
            let expected = subA.channels[0][f] + subB.channels[0][f]
            #expect(abs((tick2[dest]?.channels[0][f] ?? 0) - expected) < 1e-4)
        }

        // 3. Dynamic Update: Mute Route A in place
        let plan3 = ExecutionPlan(
            routes: [
                RouteExecutionSpec(routeID: routeAID, processObjectID: 10, outputDevice: speaker, configuration: RouteConfiguration(gain: 1.0, isMuted: true)),
                RouteExecutionSpec(routeID: routeBID, processObjectID: 20, outputDevice: speaker, configuration: RouteConfiguration(gain: 1.0))
            ],
            sourceBindings: [
                SourceBinding(sourceID: srcA, processObjectID: 10),
                SourceBinding(sourceID: srcB, processObjectID: 20)
            ],
            destinationBindings: [DestinationBinding(destinationID: dest, deviceUID: speaker.uid.rawValue)]
        )

        try await env.runtime.apply(plan3)
        let tick3 = try await env.runtime.tick(frameCount: 512)

        // Tick 3 should only contain Source B because Route A is muted
        let subB3 = sigB.subBuffer(from: 1024, frameCount: 512)
        for f in 0..<512 {
            #expect(abs((tick3[dest]?.channels[0][f] ?? 0) - subB3.channels[0][f]) < 1e-4)
        }
    }
}
