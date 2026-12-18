import Testing
import Foundation
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

// Mock providers for routability gate testing
private final class RoutabilityMockDeviceProvider: DeviceProviding, @unchecked Sendable {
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

    func currentDevices() async -> [DeviceRecord] { devices }
    func device(for uid: DeviceUID) async -> DeviceRecord? { devices.first { $0.uid == uid } }
    func defaultOutputDeviceUID() async -> DeviceUID? { devices.first?.uid }
}

private final class RoutabilityMockProcessProvider: ProcessProviding, @unchecked Sendable {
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

    func currentProcesses() async -> [ProcessRecord] { processes }
    func process(for pid: pid_t) async -> ProcessRecord? { processes.first { $0.pid == pid } }
    func applications() async -> [ApplicationIdentity] { [] }
}

@Suite("M14 Safari Routability & Compiler Gate Tests")
struct SafariRoutabilityGateTests {

    @Test("Gate 11: Tri-Partite Capability Decoupling")
    func testCapabilityDecoupling() {
        // 1. Decoupled states: An entity can be identified and audible, yet strictly non-routable
        let audibleTabIdentity = BrowserSourceIdentity(
            browser: .safari,
            windowID: "1",
            tabID: "tab-101",
            origin: "youtube.com",
            title: "YouTube Video",
            url: "https://youtube.com",
            isAudible: true
        )

        let tabSource = Source(
            id: SourceID(),
            displayName: "YouTube Video",
            kind: .application,
            identity: SourceIdentity(
                bundleIdentifier: "com.apple.Safari",
                processIdentifier: 1234,
                stablePlatformIdentifier: "safari.tab.tab-101",
                identityScope: .browserTab,
                browserIdentity: audibleTabIdentity
            ),
            capabilities: SourceCapabilities(
                identified: true,
                independentlyRoutable: false,
                supportsVolumeControl: false
            ),
            availability: .available
        )

        #expect(tabSource.capabilities.identified == true)
        #expect(tabSource.capabilities.independentlyRoutable == false)
        #expect(tabSource.identity.browserIdentity?.isAudible == true)

        // Native app has true independent routability
        let nativeAppSource = Source(
            id: SourceID(),
            displayName: "Spotify",
            kind: .application,
            identity: SourceIdentity(
                bundleIdentifier: "com.spotify.client",
                processIdentifier: 5678,
                identityScope: .application
            ),
            capabilities: SourceCapabilities(
                identified: true,
                independentlyRoutable: true,
                supportsVolumeControl: true
            ),
            availability: .available
        )

        #expect(nativeAppSource.capabilities.identified == true)
        #expect(nativeAppSource.capabilities.independentlyRoutable == true)
    }

    @Test("Gate 12: GraphCompiler Explicitly Rejects Non-Routable Tabs")
    func testCompilerRejectsNonRoutableSource() async throws {
        let compiler = GraphCompiler()

        let speaker = DeviceRecord(
            uid: "Speaker-UID",
            objectID: 10,
            name: "MacBook Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0,
            isAlive: true
        )

        let deviceProvider = RoutabilityMockDeviceProvider(devices: [speaker])
        let processProvider = RoutabilityMockProcessProvider(processes: [])

        let destID = DestinationID()
        let destination = Destination(
            id: destID,
            displayName: "MacBook Speakers",
            platformUID: "Speaker-UID",
            kind: .physicalOutput,
            capabilities: DestinationCapabilities(outputChannelCount: 2, supportedSampleRates: [48000]),
            availability: .available
        )

        // Tab Source: independentlyRoutable == false
        let tabSourceID = SourceID()
        let tabSource = Source(
            id: tabSourceID,
            displayName: "YouTube Music",
            kind: .application,
            identity: SourceIdentity(
                bundleIdentifier: "com.apple.Safari",
                processIdentifier: 1102,
                identityScope: .browserTab,
                browserIdentity: BrowserSourceIdentity(tabID: "tab-55", isAudible: true)
            ),
            capabilities: SourceCapabilities(identified: true, independentlyRoutable: false),
            availability: .available
        )

        let routeID = RouteID()
        let route = Route(
            id: routeID,
            sourceID: tabSourceID,
            destinationID: destID,
            enabled: true,
            gain: 1.0,
            balance: 0.0,
            channelMapping: ChannelMapping.stereoDirect,
            desiredState: .active,
            actualState: .idle
        )

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [tabSourceID: tabSource],
            destinationEntities: [destID: destination],
            routeEntities: [routeID: route]
        )

        let plan = try await compiler.compile(
            graph: graph,
            deviceProvider: deviceProvider,
            processProvider: processProvider
        )

        // Invariant: Non-routable sources MUST NOT produce any active execution route spec!
        #expect(plan.routes.isEmpty, "Compiler must strictly reject compiling an execution plan for a non-routable source.")
    }

    @Test("Gate 13: Routable Parent Process Compiles ExecutionPlan Successfully")
    func testCompilerAcceptsRoutableSource() async throws {
        let compiler = GraphCompiler()

        let headphones = DeviceRecord(
            uid: "AirPods-UID",
            objectID: 20,
            name: "AirPods Pro",
            manufacturer: "Apple Inc.",
            transportType: .bluetooth,
            direction: .output,
            nominalSampleRate: 48000.0,
            isAlive: true
        )

        let safariProcess = ProcessRecord(
            processObjectID: 99,
            pid: 1102,
            bundleID: "com.apple.WebKit.GPU",
            isRunning: true
        )

        let deviceProvider = RoutabilityMockDeviceProvider(devices: [headphones])
        let processProvider = RoutabilityMockProcessProvider(processes: [safariProcess])

        let destID = DestinationID()
        let destination = Destination(
            id: destID,
            displayName: "AirPods Pro",
            platformUID: "AirPods-UID",
            kind: .physicalOutput,
            capabilities: DestinationCapabilities(outputChannelCount: 2, supportedSampleRates: [48000]),
            availability: .available
        )

        // Parent Safari WebKit Process: independentlyRoutable == true
        let parentSafariSourceID = SourceID()
        let parentSafariSource = Source(
            id: parentSafariSourceID,
            displayName: "Safari (Audio Engine)",
            kind: .application,
            identity: SourceIdentity(
                bundleIdentifier: "com.apple.WebKit.GPU",
                processIdentifier: 1102,
                identityScope: .process
            ),
            capabilities: SourceCapabilities(identified: true, independentlyRoutable: true),
            availability: .available
        )

        let routeID = RouteID()
        let route = Route(
            id: routeID,
            sourceID: parentSafariSourceID,
            destinationID: destID,
            enabled: true,
            gain: 1.0,
            balance: 0.0,
            channelMapping: ChannelMapping.stereoDirect,
            desiredState: .active,
            actualState: .idle
        )

        let graph = RoutingGraph(
            revision: StateRevision(rawValue: 1),
            sourceEntities: [parentSafariSourceID: parentSafariSource],
            destinationEntities: [destID: destination],
            routeEntities: [routeID: route]
        )

        let plan = try await compiler.compile(
            graph: graph,
            deviceProvider: deviceProvider,
            processProvider: processProvider
        )

        // Invariant: Routable parent process must compile cleanly into an execution route spec!
        #expect(plan.routes.count == 1)
        let spec = plan.routes.first
        #expect(spec?.routeID == routeID)
        #expect(spec?.processObjectID == 99)
        #expect(spec?.outputDevice.uid == "AirPods-UID")
    }
}
