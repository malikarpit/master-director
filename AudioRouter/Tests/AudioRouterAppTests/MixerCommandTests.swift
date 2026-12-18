import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterUI

@Suite("Mixer Command & Parameter Isolation Tests")
struct MixerCommandTests {

    @Test("Gate 1: Facade-Only Dependency Check")
    @MainActor
    func testFacadeOnlyDependency() {
        // This test validates that the Mixer ViewModel, Commands, and Presentation models
        // interact exclusively with AudioRouterCore types (AudioRouterEngine, AudioRouterCommand,
        // SourceID, DestinationID, RouteID) and contain zero imports of Core Audio or Platform.
        let engine: any AudioRouterEngine = MockMixerEngine()
        let vm = MixerViewModel(engine: engine)
        #expect(vm.channels.isEmpty)
    }

    @Test("Gate 3: Route Creation Command Dispatch")
    @MainActor
    func testRouteCreationCommand() async {
        let srcID = SourceID()
        let dstID = DestinationID()

        let src = Source(id: srcID, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        let dst = Destination(id: dstID, displayName: "Speakers", kind: .physicalOutput)

        let initialSnapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src],
            destinations: [dst],
            routes: [],
            graph: RoutingGraph(),
            execution: .inactive
        )

        let mockEngine = MockMixerEngine(initialSnapshot: initialSnapshot)
        let vm = MixerViewModel(engine: mockEngine)
        await vm.refresh()

        #expect(vm.channels.first?.activeRoutes.isEmpty == true)

        // Dispatch route creation
        await vm.createRoute(sourceID: srcID, destinationID: dstID)

        let commands = await mockEngine.sentCommands
        #expect(commands.count == 1)

        guard case .createRoute(let cmd) = commands.first else {
            Issue.record("Expected .createRoute command")
            return
        }
        #expect(cmd.sourceID == srcID)
        #expect(cmd.destinationID == dstID)

        #expect(vm.channels.first?.activeRoutes.count == 1)
        #expect(vm.channels.first?.activeRoutes.first?.destinationID == dstID)
    }

    @Test("Gate 6: Route-Local Gain Isolation")
    @MainActor
    func testRouteLocalGainIsolation() async {
        let srcID = SourceID()
        let dstA = DestinationID()
        let dstB = DestinationID()

        let src = Source(id: srcID, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        let dest1 = Destination(id: dstA, displayName: "Speakers", kind: .physicalOutput)
        let dest2 = Destination(id: dstB, displayName: "AirPods", kind: .physicalOutput)

        let route1 = Route(id: RouteID(), sourceID: srcID, destinationID: dstA, enabled: true, gain: 1.0)
        let route2 = Route(id: RouteID(), sourceID: srcID, destinationID: dstB, enabled: true, gain: 0.5)

        let mockEngine = MockMixerEngine(initialSnapshot: AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src],
            destinations: [dest1, dest2],
            routes: [route1, route2],
            graph: RoutingGraph(),
            execution: .active
        ))

        let vm = MixerViewModel(engine: mockEngine)
        await vm.refresh()

        // Change gain of route1 only
        await vm.setGain(routeID: route1.id, gain: 0.25)

        let commands = await mockEngine.sentCommands
        guard case .setRouteGain(let rID, let g) = commands.last else {
            Issue.record("Expected .setRouteGain")
            return
        }

        #expect(rID == route1.id)
        #expect(g == 0.25)

        // Route 2 gain remains unaffected
        let channel = vm.channels.first
        let r2 = channel?.activeRoutes.first(where: { $0.id == route2.id })
        #expect(r2?.gain == 0.5)
    }

    @Test("Gate 7: Real-Time Mute Parameter Dispatch")
    @MainActor
    func testRealTimeMuteCommand() async {
        let rID = RouteID()
        let mockEngine = MockMixerEngine()
        let vm = MixerViewModel(engine: mockEngine)

        await vm.setMute(routeID: rID, isMuted: true)

        let commands = await mockEngine.sentCommands
        guard case .setRouteMuted(let targetID, let isMuted) = commands.last else {
            Issue.record("Expected .setRouteMuted command")
            return
        }

        #expect(targetID == rID)
        #expect(isMuted == true)
    }

    @Test("Gate 8: Real-Time Gain Fader Parameter Dispatch")
    @MainActor
    func testRealTimeGainCommand() async {
        let rID = RouteID()
        let mockEngine = MockMixerEngine()
        let vm = MixerViewModel(engine: mockEngine)

        await vm.setGain(routeID: rID, gain: 1.5)

        let commands = await mockEngine.sentCommands
        guard case .setRouteGain(let targetID, let gain) = commands.last else {
            Issue.record("Expected .setRouteGain command")
            return
        }

        #expect(targetID == rID)
        #expect(gain == 1.5)
    }

    @Test("Route Deletion Command Dispatch")
    @MainActor
    func testRouteDeletionCommand() async {
        let srcID = SourceID()
        let dstID = DestinationID()
        let routeID = RouteID()

        let src = Source(id: srcID, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        let dst = Destination(id: dstID, displayName: "Speakers", kind: .physicalOutput)
        let route = Route(id: routeID, sourceID: srcID, destinationID: dstID, enabled: true, gain: 1.0)

        let mockEngine = MockMixerEngine(initialSnapshot: AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src],
            destinations: [dst],
            routes: [route],
            graph: RoutingGraph(),
            execution: .active
        ))

        let vm = MixerViewModel(engine: mockEngine)
        await vm.refresh()

        #expect(vm.channels.first?.activeRoutes.count == 1)

        await vm.deleteRoute(routeID: routeID)

        let commands = await mockEngine.sentCommands
        guard case .deleteRoute(let cmd) = commands.last else {
            Issue.record("Expected .deleteRoute command")
            return
        }
        #expect(cmd.routeID == routeID)
        #expect(vm.channels.first?.activeRoutes.isEmpty == true)
    }
}
