import Testing
import Foundation
@testable import AudioRouterCore

@Suite("Multi-Route Matrix & Isolation Tests")
struct MultiRouteMatrixTests {

    let speaker = DeviceRecord(
        uid: "BuiltInSpeakerDevice",
        objectID: 106,
        name: "MacBook Air Speakers",
        manufacturer: "Apple Inc.",
        transportType: .builtIn,
        direction: .output,
        nominalSampleRate: 44100.0,
        isAlive: true
    )

    let airPods = DeviceRecord(
        uid: "20-F4-D4-80-A9-AE:output",
        objectID: 124,
        name: "Arpit’s AirPods",
        manufacturer: "Apple Inc.",
        transportType: .bluetooth,
        direction: .output,
        nominalSampleRate: 48000.0,
        isAlive: true
    )

    let spotifyProc = ProcessRecord(
        processObjectID: 137,
        pid: 906,
        bundleID: "com.spotify.client",
        isRunning: true
    )

    let safariProc = ProcessRecord(
        processObjectID: 143,
        pid: 1102,
        bundleID: "com.apple.WebKit.GPU",
        isRunning: true
    )

    @Test("Test A: 1→N Fan-Out Graph Compilation")
    func test1ToNFanOut() async throws {
        let deviceProvider = MockDeviceProvider(devices: [speaker, airPods])
        let processProvider = MockProcessProvider(processes: [spotifyProc])

        let source = SourceEndpoint(
            bundleID: "com.spotify.client",
            processObjectID: spotifyProc.processObjectID,
            displayName: "Spotify"
        )
        let destSpeaker = DestinationEndpoint(deviceUID: speaker.uid, displayName: speaker.name)
        let destAirPods = DestinationEndpoint(deviceUID: airPods.uid, displayName: airPods.name)

        let route1 = Route(
            source: source,
            destination: destSpeaker,
            configuration: RouteConfiguration(gain: 1.0, isMuted: false)
        )
        let route2 = Route(
            source: source,
            destination: destAirPods,
            configuration: RouteConfiguration(gain: 0.7, isMuted: false)
        )

        let plan = try await GraphCompiler().compile(
            routes: [route1, route2],
            deviceProvider: deviceProvider,
            processProvider: processProvider
        )

        #expect(plan.routes.count == 2)
        #expect(plan.routes.contains { $0.outputDevice.uid == speaker.uid })
        #expect(plan.routes.contains { $0.outputDevice.uid == airPods.uid })
        #expect(plan.routes.allSatisfy { $0.processObjectID == spotifyProc.processObjectID })
    }

    @Test("Test B: N→1 Mix-In Graph Compilation")
    func testNTo1MixIn() async throws {
        let deviceProvider = MockDeviceProvider(devices: [speaker])
        let processProvider = MockProcessProvider(processes: [spotifyProc, safariProc])

        let sourceSpotify = SourceEndpoint(
            bundleID: "com.spotify.client",
            processObjectID: spotifyProc.processObjectID,
            displayName: "Spotify"
        )
        let sourceSafari = SourceEndpoint(
            bundleID: "com.apple.WebKit.GPU",
            processObjectID: safariProc.processObjectID,
            displayName: "Safari"
        )
        let destSpeaker = DestinationEndpoint(deviceUID: speaker.uid, displayName: speaker.name)

        let routeSpotify = Route(source: sourceSpotify, destination: destSpeaker)
        let routeSafari = Route(source: sourceSafari, destination: destSpeaker)

        let plan = try await GraphCompiler().compile(
            routes: [routeSpotify, routeSafari],
            deviceProvider: deviceProvider,
            processProvider: processProvider
        )

        #expect(plan.routes.count == 2)
        let procIDs = Set(plan.routes.map(\.processObjectID))
        #expect(procIDs == [spotifyProc.processObjectID, safariProc.processObjectID])
        #expect(plan.routes.allSatisfy { $0.outputDevice.uid == speaker.uid })
    }

    @Test("Test C: N→N Full Matrix Routing Compilation")
    func testNToNMatrix() async throws {
        let deviceProvider = MockDeviceProvider(devices: [speaker, airPods])
        let processProvider = MockProcessProvider(processes: [spotifyProc, safariProc])

        let sourceSpotify = SourceEndpoint(bundleID: "com.spotify.client", processObjectID: spotifyProc.processObjectID, displayName: "Spotify")
        let sourceSafari = SourceEndpoint(bundleID: "com.apple.WebKit.GPU", processObjectID: safariProc.processObjectID, displayName: "Safari")

        let destSpeaker = DestinationEndpoint(deviceUID: speaker.uid, displayName: speaker.name)
        let destAirPods = DestinationEndpoint(deviceUID: airPods.uid, displayName: airPods.name)

        // Spotify -> Speakers, Spotify -> AirPods, Safari -> AirPods
        let route1 = Route(source: sourceSpotify, destination: destSpeaker)
        let route2 = Route(source: sourceSpotify, destination: destAirPods)
        let route3 = Route(source: sourceSafari, destination: destAirPods)

        let plan = try await GraphCompiler().compile(
            routes: [route1, route2, route3],
            deviceProvider: deviceProvider,
            processProvider: processProvider
        )

        #expect(plan.routes.count == 3)
    }

    @Test("Test D: Route Parameter Isolation")
    func testRouteParameterIsolation() {
        let source = SourceEndpoint(bundleID: "com.spotify.client", displayName: "Spotify")
        let dest1 = DestinationEndpoint(deviceUID: speaker.uid, displayName: speaker.name)
        let dest2 = DestinationEndpoint(deviceUID: airPods.uid, displayName: airPods.name)

        var route1 = Route(
            id: RouteID(),
            source: source,
            destination: dest1,
            configuration: RouteConfiguration(gain: 1.0, isMuted: false)
        )
        let route2 = Route(
            id: RouteID(),
            source: source,
            destination: dest2,
            configuration: RouteConfiguration(gain: 0.8, isMuted: false)
        )

        // Mute and adjust gain on Route 1 only
        let updatedConfig1 = RouteConfiguration(gain: 0.2, isMuted: true)
        route1.configuration = updatedConfig1

        // Route 1 is muted at 0.2 gain
        #expect(route1.configuration.gain == 0.2)
        #expect(route1.configuration.isMuted == true)

        // Route 2 is completely isolated and unchanged at 0.8 gain, unmuted
        #expect(route2.configuration.gain == 0.8)
        #expect(route2.configuration.isMuted == false)
    }

    @Test("Test E: Dead Device Pruning in Multi-Route Matrix")
    func testDeadDevicePruning() async throws {
        var disconnectedAirPods = airPods
        disconnectedAirPods.isAlive = false // Unplugged or dead

        let deviceProvider = MockDeviceProvider(devices: [speaker, disconnectedAirPods])
        let processProvider = MockProcessProvider(processes: [spotifyProc])

        let source = SourceEndpoint(bundleID: "com.spotify.client", processObjectID: spotifyProc.processObjectID, displayName: "Spotify")
        let destSpeaker = DestinationEndpoint(deviceUID: speaker.uid, displayName: speaker.name)
        let destAirPods = DestinationEndpoint(deviceUID: disconnectedAirPods.uid, displayName: disconnectedAirPods.name)

        let routeToSpeakers = Route(source: source, destination: destSpeaker)
        let routeToAirPods = Route(source: source, destination: destAirPods)

        let plan = try await GraphCompiler().compile(
            routes: [routeToSpeakers, routeToAirPods],
            deviceProvider: deviceProvider,
            processProvider: processProvider
        )

        // Route to speakers is alive and compiled; route to dead AirPods is safely omitted
        #expect(plan.routes.count == 1)
        #expect(plan.routes.first?.outputDevice.uid == speaker.uid)
    }
}
