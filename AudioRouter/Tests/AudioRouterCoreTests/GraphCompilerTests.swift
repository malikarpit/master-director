import Testing
import Foundation
@testable import AudioRouterCore

// Mock providers for compiler testing without CoreAudio hardware

final class MockDeviceProvider: DeviceProviding, @unchecked Sendable {
    var devices: [DeviceRecord]

    init(devices: [DeviceRecord]) {
        self.devices = devices
    }

    func observeDevices() async -> AsyncStream<[DeviceRecord]> {
        AsyncStream { continuation in
            continuation.yield(self.devices)
            continuation.finish()
        }
    }

    func currentDevices() async -> [DeviceRecord] {
        devices
    }

    func device(for uid: DeviceUID) async -> DeviceRecord? {
        devices.first { $0.uid == uid }
    }

    func defaultOutputDeviceUID() async -> DeviceUID? {
        devices.first?.uid
    }
}

final class MockProcessProvider: ProcessProviding, @unchecked Sendable {
    var processes: [ProcessRecord]

    init(processes: [ProcessRecord]) {
        self.processes = processes
    }

    func observeProcesses() async -> AsyncStream<[ProcessRecord]> {
        AsyncStream { continuation in
            continuation.yield(self.processes)
            continuation.finish()
        }
    }

    func currentProcesses() async -> [ProcessRecord] {
        processes
    }

    func process(for pid: pid_t) async -> ProcessRecord? {
        processes.first { $0.pid == pid }
    }

    func applications() async -> [ApplicationIdentity] {
        []
    }
}

@Suite("GraphCompiler & ExecutionPlan Tests")
struct GraphCompilerTests {

    @Test("Compiles active valid routes successfully")
    func testCompilerSuccess() async throws {
        let speaker = DeviceRecord(
            uid: "BuiltInSpeakerDevice",
            objectID: 101,
            name: "MacBook Air Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0,
            isAlive: true
        )
        let spotifyProc = ProcessRecord(
            processObjectID: 202,
            pid: 1234,
            bundleID: "com.spotify.client",
            isRunning: true
        )

        let deviceProvider = MockDeviceProvider(devices: [speaker])
        let processProvider = MockProcessProvider(processes: [spotifyProc])

        let source = SourceEndpoint(
            bundleID: "com.spotify.client",
            processObjectID: 202,
            displayName: "Spotify"
        )
        let dest = DestinationEndpoint(
            deviceUID: "BuiltInSpeakerDevice",
            displayName: "Speakers"
        )
        let route = Route(
            source: source,
            destination: dest,
            configuration: RouteConfiguration(gain: 0.9, isMuted: false, muteSource: true),
            desiredState: .active
        )

        let compiler = GraphCompiler()
        let plan = try await compiler.compile(
            routes: [route],
            deviceProvider: deviceProvider,
            processProvider: processProvider
        )

        #expect(plan.routes.count == 1)
        let spec = plan.routes[0]
        #expect(spec.routeID == route.id)
        #expect(spec.processObjectID == 202)
        #expect(spec.outputDevice.uid == "BuiltInSpeakerDevice")
        #expect(spec.configuration.gain == 0.9)
        #expect(spec.configuration.muteSource == true)
    }

    @Test("Skips routes when source or destination is unavailable")
    func testCompilerSkipping() async throws {
        let deadDevice = DeviceRecord(
            uid: "OfflineHeadphones",
            objectID: 999,
            name: "Headphones",
            manufacturer: "Apple Inc.",
            transportType: .bluetooth,
            direction: .output,
            nominalSampleRate: 48000.0,
            isAlive: false // Device is dead / unplugged
        )
        let deviceProvider = MockDeviceProvider(devices: [deadDevice])
        let processProvider = MockProcessProvider(processes: []) // No processes

        let source = SourceEndpoint(bundleID: "com.spotify.client", displayName: "Spotify")
        let dest = DestinationEndpoint(deviceUID: "OfflineHeadphones", displayName: "Headphones")
        let route = Route(source: source, destination: dest)
        let compiler = GraphCompiler()
        let plan = try await compiler.compile(
            routes: [route],
            deviceProvider: deviceProvider,
            processProvider: processProvider
        )

        #expect(plan.routes.isEmpty)
    }

    @Test("Rejects duplicate source-to-destination routes via canonical RoutingGraph compiler")
    func testCompilerRejectsDuplicateRoutes() async throws {
        let speaker = DeviceRecord(
            uid: "BuiltInSpeakerDevice",
            objectID: 101,
            name: "Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0
        )
        let process = ProcessRecord(
            processObjectID: 202,
            pid: 1234,
            bundleID: "com.example.app",
            isRunning: true
        )
        let srcID = SourceID()
        let dstID = DestinationID()
        let source = Source(id: srcID, displayName: "Example", kind: .application,
                            identity: SourceIdentity(bundleIdentifier: "com.example.app",
                                                     processIdentifier: Int32(process.pid)))
        let destination = Destination(id: dstID, displayName: speaker.name,
                                      platformUID: speaker.uid.rawValue, kind: .physicalOutput,
                                      capabilities: DestinationCapabilities())
        // Two routes with the same source→destination pair trigger .duplicateRoute
        let route1 = Route(id: RouteID(), sourceID: srcID, destinationID: dstID)
        let route2 = Route(id: RouteID(), sourceID: srcID, destinationID: dstID)
        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [srcID: source],
            destinationEntities: [dstID: destination],
            routeEntities: [route1.id: route1, route2.id: route2]
        )
        do {
            _ = try await GraphCompiler().compile(
                graph: graph,
                deviceProvider: MockDeviceProvider(devices: [speaker]),
                processProvider: MockProcessProvider(processes: [process])
            )
            Issue.record("Duplicate routes should fail compilation")
        } catch let AudioRouterError.graphValidationError(error) {
            #expect(error == .duplicateRoute(source: srcID, destination: dstID))
        }
    }

    @Test("Uses negotiated source rate in the domain execution binding")
    func testCompilerUsesNegotiatedSampleRate() async throws {
        let speaker = DeviceRecord(
            uid: "BuiltInSpeakerDevice",
            objectID: 101,
            name: "Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0,
            availableSampleRates: [SampleRateRange(singleRate: 44100.0)],
            outputChannelCount: 2
        )
        let process = ProcessRecord(
            processObjectID: 202,
            pid: 1234,
            bundleID: "com.example.app",
            isRunning: true
        )
        let source = Source(
            displayName: "Example",
            kind: .application,
            identity: SourceIdentity(
                bundleIdentifier: "com.example.app",
                processIdentifier: 1234,
                identityScope: .application
            ),
            format: AudioFormatDescriptor(sampleRate: 44100.0)
        )
        let destination = Destination(
            displayName: "Speakers",
            platformUID: speaker.uid.rawValue
        )
        let route = Route(sourceID: source.id, destinationID: destination.id)
        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 2),
            sourceEntities: [source.id: source],
            destinationEntities: [destination.id: destination],
            routeEntities: [route.id: route]
        )

        let plan = try await GraphCompiler().compile(
            graph: graph,
            deviceProvider: MockDeviceProvider(devices: [speaker]),
            processProvider: MockProcessProvider(processes: [process])
        )

        #expect(plan.destinationBindings.first?.sampleRate == 44100.0)
        #expect(plan.routeExecutions.first?.processing.requiresSampleRateConversion == false)
        #expect(plan.routeExecutions.first?.processing.requiresChannelConversion == false)
    }

    @Test("Compiles a route for a dormant process object so it can be pre-armed")
    func testCompilerCompilesDormantProcess() async throws {
        let speaker = DeviceRecord(
            uid: "BuiltInSpeakerDevice",
            objectID: 101,
            name: "Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0
        )
        let dormantSpotify = ProcessRecord(
            processObjectID: 202,
            pid: 1234,
            bundleID: "com.spotify.client",
            isRunning: false
        )
        let source = SourceEndpoint(
            bundleID: "com.spotify.client",
            processObjectID: dormantSpotify.processObjectID,
            displayName: "Spotify"
        )
        let destination = DestinationEndpoint(deviceUID: speaker.uid, displayName: speaker.name)
        let route = Route(source: source, destination: destination)
        let plan = try await GraphCompiler().compile(
            routes: [route],
            deviceProvider: MockDeviceProvider(devices: [speaker]),
            processProvider: MockProcessProvider(processes: [dormantSpotify])
        )

        #expect(plan.routes.count == 1)
        #expect(plan.routes.first?.processObjectID == 202)
    }

    @Test("Does not compile a route for an unavailable process object")
    func testCompilerSkipsUnavailableProcess() async throws {
        let speaker = DeviceRecord(
            uid: "BuiltInSpeakerDevice",
            objectID: 101,
            name: "Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0
        )
        let source = SourceEndpoint(
            bundleID: "com.nonexistent.app",
            processObjectID: 9999,
            displayName: "Nonexistent"
        )
        let destination = DestinationEndpoint(deviceUID: speaker.uid, displayName: speaker.name)
        let route = Route(source: source, destination: destination)
        let plan = try await GraphCompiler().compile(
            routes: [route],
            deviceProvider: MockDeviceProvider(devices: [speaker]),
            processProvider: MockProcessProvider(processes: []) // No processes running
        )

        #expect(plan.routes.isEmpty)
    }

    @Test("ExecutionPlanDiff calculates added, removed, and updated correctly")
    func testPlanDiff() {
        let speaker = DeviceRecord(
            uid: "BuiltInSpeakerDevice",
            objectID: 101,
            name: "Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0
        )

        let route1 = RouteID()
        let route2 = RouteID()

        let spec1 = RouteExecutionSpec(
            routeID: route1,
            processObjectID: 10,
            outputDevice: speaker,
            configuration: RouteConfiguration(gain: 1.0)
        )
        let spec2 = RouteExecutionSpec(
            routeID: route2,
            processObjectID: 20,
            outputDevice: speaker,
            configuration: RouteConfiguration(gain: 0.5)
        )

        let planA = ExecutionPlan(revision: GraphRevision(value: 1), routes: [spec1, spec2])

        // Plan B: spec1 has updated gain to 0.7, spec2 is removed, spec3 is added
        let route3 = RouteID()
        let spec1Updated = RouteExecutionSpec(
            routeID: route1,
            processObjectID: 10,
            outputDevice: speaker,
            configuration: RouteConfiguration(gain: 0.7)
        )
        let spec3 = RouteExecutionSpec(
            routeID: route3,
            processObjectID: 30,
            outputDevice: speaker,
            configuration: RouteConfiguration(gain: 1.0)
        )

        let planB = ExecutionPlan(revision: GraphRevision(value: 2), routes: [spec1Updated, spec3])

        let diff = ExecutionPlanDiff.compute(from: planA, to: planB)
        #expect(diff.added.map(\.routeID) == [route3])
        #expect(diff.removed.map(\.routeID) == [route2])
        #expect(diff.updated.map(\.routeID) == [route1])
        #expect(diff.updated.first?.configuration.gain == 0.7)
    }
}

@Suite("Canonical RoutingGraph Compiler Tests")
struct CanonicalRoutingGraphCompilerTests {

    private func makeHarness() -> (
        speaker: DeviceRecord,
        process: ProcessRecord,
        deviceProvider: MockDeviceProvider,
        processProvider: MockProcessProvider
    ) {
        let speaker = DeviceRecord(
            uid: "BuiltInSpeakerDevice",
            objectID: 101,
            name: "MacBook Air Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0,
            isAlive: true
        )
        let process = ProcessRecord(
            processObjectID: 202,
            pid: 1234,
            bundleID: "com.spotify.client",
            isRunning: true
        )
        let deviceProvider = MockDeviceProvider(devices: [speaker])
        let processProvider = MockProcessProvider(processes: [process])
        return (speaker, process, deviceProvider, processProvider)
    }

    @Test("Compiles canonical RoutingGraph successfully with domain entities")
    func testCompileCanonicalRoutingGraphSuccess() async throws {
        let (speaker, process, deviceProvider, processProvider) = makeHarness()

        let srcID = SourceID()
        let dstID = DestinationID()
        let routeID = RouteID()

        let source = Source(
            id: srcID,
            displayName: "Spotify",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.spotify.client", processIdentifier: process.pid)
        )
        let destination = Destination(
            id: dstID,
            displayName: speaker.name,
            platformUID: speaker.uid.rawValue,
            kind: .physicalOutput
        )
        let route = Route(
            id: routeID,
            sourceID: srcID,
            destinationID: dstID,
            enabled: true,
            gain: 1.0,
            balance: 0.0
        )

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [srcID: source],
            destinationEntities: [dstID: destination],
            routeEntities: [routeID: route]
        )

        let plan = try await GraphCompiler().compile(
            graph: graph,
            deviceProvider: deviceProvider,
            processProvider: processProvider
        )

        #expect(plan.routes.count == 1)
        #expect(plan.routes.first?.routeID == routeID)
        #expect(plan.routes.first?.processObjectID == process.processObjectID)
        #expect(plan.routes.first?.outputDevice.uid == speaker.uid)
        #expect(plan.routeExecutions.count == 1)
    }

    @Test("Skips non-routable sources during compilation")
    func testCompileCanonicalRoutingGraphSkipsNonRoutable() async throws {
        let (speaker, process, deviceProvider, processProvider) = makeHarness()

        let srcID = SourceID()
        let dstID = DestinationID()
        let routeID = RouteID()

        let nonRoutableSource = Source(
            id: srcID,
            displayName: "System Beep",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.apple.systemsound"),
            capabilities: SourceCapabilities(identified: true, independentlyRoutable: false)
        )
        let destination = Destination(
            id: dstID,
            displayName: speaker.name,
            platformUID: speaker.uid.rawValue,
            kind: .physicalOutput
        )
        let route = Route(id: routeID, sourceID: srcID, destinationID: dstID)

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [srcID: nonRoutableSource],
            destinationEntities: [dstID: destination],
            routeEntities: [routeID: route]
        )

        let plan = try await GraphCompiler().compile(
            graph: graph,
            deviceProvider: deviceProvider,
            processProvider: processProvider
        )

        #expect(plan.routes.isEmpty)
    }

    @Test("Negotiates format correctly between canonical source and destination")
    func testCompileCanonicalRoutingGraphNegotiatesFormat() async throws {
        let studioDAC = DeviceRecord(
            uid: "StudioDAC96k",
            objectID: 303,
            name: "Studio DAC",
            manufacturer: "ProAudio",
            transportType: .usb,
            direction: .output,
            nominalSampleRate: 96000.0,
            availableSampleRates: [
                SampleRateRange(singleRate: 44100.0),
                SampleRateRange(singleRate: 48000.0),
                SampleRateRange(singleRate: 96000.0),
                SampleRateRange(singleRate: 192000.0)
            ],
            isAlive: true
        )
        let process = ProcessRecord(
            processObjectID: 202,
            pid: 1234,
            bundleID: "com.spotify.client",
            isRunning: true
        )
        let deviceProvider = MockDeviceProvider(devices: [studioDAC])
        let processProvider = MockProcessProvider(processes: [process])

        let srcID = SourceID()
        let dstID = DestinationID()
        let routeID = RouteID()

        let source = Source(
            id: srcID,
            displayName: "Spotify",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.spotify.client", processIdentifier: process.pid),
            format: .standardProcessing
        )
        let destination = Destination(
            id: dstID,
            displayName: studioDAC.name,
            platformUID: studioDAC.uid.rawValue,
            kind: .physicalOutput,
            capabilities: DestinationCapabilities(
                outputChannelCount: 2,
                supportedSampleRates: [44100.0, 48000.0, 96000.0, 192000.0]
            )
        )
        let route = Route(id: routeID, sourceID: srcID, destinationID: dstID)

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [srcID: source],
            destinationEntities: [dstID: destination],
            routeEntities: [routeID: route]
        )

        let plan = try await GraphCompiler().compile(
            graph: graph,
            deviceProvider: deviceProvider,
            processProvider: processProvider
        )

        #expect(plan.routes.count == 1)
        #expect(plan.destinationBindings.first?.sampleRate == 96000.0)
    }

    @Test("Rejects canonical graph with invalid invariant during compilation")
    func testCompileCanonicalRoutingGraphRejectsInvalidInvariants() async throws {
        let (_, _, deviceProvider, processProvider) = makeHarness()
        let srcID = SourceID()
        let dstID = DestinationID()
        let badRouteID = RouteID()
        let route = Route(id: badRouteID, sourceID: srcID, destinationID: dstID)

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [srcID: Source(id: srcID, displayName: "Src", kind: .application, identity: SourceIdentity())],
            destinationEntities: [:],
            routeEntities: [badRouteID: route]
        )

        await #expect(throws: AudioRouterError.self) {
            try await GraphCompiler().compile(
                graph: graph,
                deviceProvider: deviceProvider,
                processProvider: processProvider
            )
        }
    }

    @Test("GraphCompiler throws AudioRouterError.compilationFailed when format negotiation fails")
    func testCompilerRejectsIncompatibleFormatNegotiationWithCompilationFailed() async throws {
        // Destination device strictly only supports 96000Hz, nominal 48000Hz
        let strictDevice = DeviceRecord(
            uid: "StrictDeviceUID",
            objectID: 301,
            name: "Strict Output",
            manufacturer: "Test",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0,
            availableSampleRates: [SampleRateRange(minimum: 96000.0, maximum: 96000.0)],
            isAlive: true
        )
        let process = ProcessRecord(
            processObjectID: 202,
            pid: 1234,
            bundleID: "com.spotify.client",
            isRunning: true
        )
        let deviceProvider = MockDeviceProvider(devices: [strictDevice])
        let processProvider = MockProcessProvider(processes: [process])

        let srcID = SourceID()
        let dstID = DestinationID()
        let routeID = RouteID()

        // Source produces 44100Hz which is not supported by strictDevice (96000Hz only)
        // Dest nominal is 48000Hz which is also not supported by availableSampleRates (96000Hz only)
        let source = Source(
            id: srcID,
            displayName: "Spotify",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.spotify.client", processIdentifier: 1234, identityScope: .application),
            format: AudioFormatDescriptor(sampleRate: 44100.0, channelCount: 2)
        )
        let destination = Destination(
            id: dstID,
            displayName: "Strict Output",
            platformUID: "StrictDeviceUID",
            kind: .physicalOutput
        )
        let route = Route(id: routeID, sourceID: srcID, destinationID: dstID)

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [srcID: source],
            destinationEntities: [dstID: destination],
            routeEntities: [routeID: route]
        )

        do {
            _ = try await GraphCompiler().compile(
                graph: graph,
                deviceProvider: deviceProvider,
                processProvider: processProvider
            )
            #expect(Bool(false), "Should have thrown AudioRouterError.compilationFailed")
        } catch AudioRouterError.compilationFailed(let message) {
            #expect(message.contains("Format negotiation failed"))
            #expect(message.contains("Spotify"))
            #expect(message.contains("Strict Output"))
        } catch {
            #expect(Bool(false), "Expected AudioRouterError.compilationFailed but got: \(error)")
        }
    }

}
