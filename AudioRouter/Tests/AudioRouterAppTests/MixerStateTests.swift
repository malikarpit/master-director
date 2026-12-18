import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterUI

// ── Mock AudioRouterEngine for UI Testing ──

final class TestBroadcaster<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<T>.Continuation] = [:]

    func subscribe() -> AsyncStream<T> {
        let id = UUID()
        return AsyncStream { continuation in
            lock.withLock {
                continuations[id] = continuation
            }
            continuation.onTermination = { [weak self] _ in
                self?.lock.withLock {
                    _ = self?.continuations.removeValue(forKey: id)
                }
            }
        }
    }

    func yield(_ value: T) {
        let targets = lock.withLock {
            Array(continuations.values)
        }
        for target in targets {
            target.yield(value)
        }
    }
}

actor MockMixerEngine: AudioRouterEngine {
    private var currentSnapshotData: AudioRouterSnapshot
    private(set) var sentCommands: [AudioRouterCommand] = []

    private let eventBroadcaster = TestBroadcaster<AudioRouterEvent>()
    private let meterBroadcaster = TestBroadcaster<MeterSnapshot>()

    init(initialSnapshot: AudioRouterSnapshot? = nil) {
        self.currentSnapshotData = initialSnapshot ?? AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [],
            destinations: [],
            routes: [],
            graph: RoutingGraph(),
            execution: .inactive
        )
    }

    func updateSnapshot(_ newSnapshot: AudioRouterSnapshot) {
        self.currentSnapshotData = newSnapshot
        eventBroadcaster.yield(.stateChanged(revision: newSnapshot.revision, snapshot: newSnapshot))
    }

    nonisolated func yieldMeter(_ snapshot: MeterSnapshot) {
        meterBroadcaster.yield(snapshot)
    }

    func snapshot() async -> AudioRouterSnapshot {
        currentSnapshotData
    }

    func send(_ command: AudioRouterCommand) async throws {
        sentCommands.append(command)

        switch command {
        case .createRoute(let cmd):
            let newRoute = Route(
                id: RouteID(),
                sourceID: cmd.sourceID,
                destinationID: cmd.destinationID,
                enabled: cmd.enabled,
                gain: cmd.gain,
                balance: cmd.balance
            )
            var routes = currentSnapshotData.routes
            routes.append(newRoute)
            let newRev = currentSnapshotData.revision.next()
            currentSnapshotData = AudioRouterSnapshot(
                revision: newRev,
                sources: currentSnapshotData.sources,
                destinations: currentSnapshotData.destinations,
                routes: routes,
                graph: RoutingGraph(),
                execution: .active
            )
            eventBroadcaster.yield(.routeChanged(newRoute))
            eventBroadcaster.yield(.stateChanged(revision: newRev, snapshot: currentSnapshotData))
        case .deleteRoute(let cmd):
            var routes = currentSnapshotData.routes
            routes.removeAll { $0.id == cmd.routeID }
            let newRev = currentSnapshotData.revision.next()
            currentSnapshotData = AudioRouterSnapshot(
                revision: newRev,
                sources: currentSnapshotData.sources,
                destinations: currentSnapshotData.destinations,
                routes: routes,
                graph: RoutingGraph(),
                execution: routes.isEmpty ? .inactive : .active
            )
            eventBroadcaster.yield(.routeRemoved(cmd.routeID))
            eventBroadcaster.yield(.stateChanged(revision: newRev, snapshot: currentSnapshotData))
        default:
            break
        }
    }

    nonisolated func events() -> AsyncStream<AudioRouterEvent> {
        eventBroadcaster.subscribe()
    }

    nonisolated func meters() -> AsyncStream<MeterSnapshot> {
        meterBroadcaster.subscribe()
    }

    func capabilities() async -> EngineCapabilities {
        .standard
    }

    func diagnostics() async -> DiagnosticsSnapshot {
        DiagnosticsSnapshot()
    }
}

// ── Test Suite: Mixer State & Presentation Modeling ──

@Suite("Mixer State & Snapshot Presentation Tests")
struct MixerStateTests {

    @Test("Gate 2: Snapshot Rendering Verification")
    @MainActor
    func testSnapshotRendering() async {
        let sourceID = SourceID()
        let destID = DestinationID()

        let src = Source(
            id: sourceID,
            displayName: "Spotify",
            kind: .application,
            identity: SourceIdentity(bundleIdentifier: "com.spotify.client"),
            availability: .available
        )
        let dst = Destination(
            id: destID,
            displayName: "MacBook Air Speakers",
            kind: .physicalOutput,
            capabilities: DestinationCapabilities(outputChannelCount: 2, supportedSampleRates: [44100.0]),
            availability: .available
        )
        let route = Route(
            id: RouteID(),
            sourceID: sourceID,
            destinationID: destID,
            enabled: true,
            gain: 1.0,
            balance: 0.0
        )

        let snapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 10),
            sources: [src],
            destinations: [dst],
            routes: [route],
            graph: RoutingGraph(),
            execution: .active
        )

        let mockEngine = MockMixerEngine(initialSnapshot: snapshot)
        let vm = MixerViewModel(engine: mockEngine)
        await vm.refresh()

        #expect(vm.channels.count == 1)
        #expect(vm.channels.first?.title == "Spotify")
        #expect(vm.channels.first?.isAvailable == true)
        #expect(vm.channels.first?.activeRoutes.count == 1)

        #expect(vm.destinations.count == 1)
        #expect(vm.destinations.first?.title == "MacBook Air Speakers")
        #expect(vm.destinations.first?.incomingSourceIDs == [sourceID])
    }

    @Test("Gate 4: 1→N Fan-Out Route Grouping")
    @MainActor
    func test1ToNFanOutPresentation() async {
        let sourceID = SourceID()
        let destA = DestinationID()
        let destB = DestinationID()

        let src = Source(id: sourceID, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        let dstA = Destination(id: destA, displayName: "Speakers", kind: .physicalOutput)
        let dstB = Destination(id: destB, displayName: "AirPods", kind: .physicalOutput)

        let routeA = Route(id: RouteID(), sourceID: sourceID, destinationID: destA, enabled: true, gain: 1.0, balance: 0.0)
        let routeB = Route(id: RouteID(), sourceID: sourceID, destinationID: destB, enabled: true, gain: 0.5, balance: -0.5)

        let snapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 2),
            sources: [src],
            destinations: [dstA, dstB],
            routes: [routeA, routeB],
            graph: RoutingGraph(),
            execution: .active
        )

        let mockEngine = MockMixerEngine(initialSnapshot: snapshot)
        let vm = MixerViewModel(engine: mockEngine)
        await vm.refresh()

        let channel = vm.channels.first(where: { $0.id == sourceID })
        #expect(channel != nil)
        #expect(channel?.activeRoutes.count == 2)

        let rA = channel?.activeRoutes.first(where: { $0.destinationID == destA })
        let rB = channel?.activeRoutes.first(where: { $0.destinationID == destB })
        #expect(rA?.gain == 1.0)
        #expect(rB?.gain == 0.5)
        #expect(rB?.destinationName == "AirPods")
    }

    @Test("Gate 5: N→1 Mix-In Destination Aggregation")
    @MainActor
    func testNTo1MixInPresentation() async {
        let srcA = SourceID()
        let srcB = SourceID()
        let destID = DestinationID()

        let source1 = Source(id: srcA, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        let source2 = Source(id: srcB, displayName: "Safari", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.apple.Safari"))
        let dst = Destination(id: destID, displayName: "AirPods", kind: .physicalOutput)

        let route1 = Route(id: RouteID(), sourceID: srcA, destinationID: destID, enabled: true, gain: 1.0)
        let route2 = Route(id: RouteID(), sourceID: srcB, destinationID: destID, enabled: true, gain: 0.8)

        let snapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 3),
            sources: [source1, source2],
            destinations: [dst],
            routes: [route1, route2],
            graph: RoutingGraph(),
            execution: .active
        )

        let mockEngine = MockMixerEngine(initialSnapshot: snapshot)
        let vm = MixerViewModel(engine: mockEngine)
        await vm.refresh()

        let destination = vm.destinations.first(where: { $0.id == destID })
        #expect(destination != nil)
        #expect(destination?.incomingSourceIDs.count == 2)
        #expect(destination?.incomingSourceIDs.contains(srcA) == true)
        #expect(destination?.incomingSourceIDs.contains(srcB) == true)
    }

    @Test("Gate 10 & 11: Device Disconnect and Recovery Lifecycle")
    @MainActor
    func testDeviceDisconnectAndRecovery() async {
        let srcID = SourceID()
        let dstID = DestinationID()

        let src = Source(id: srcID, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        var dst = Destination(id: dstID, displayName: "AirPods", kind: .physicalOutput, availability: .available)
        let route = Route(id: RouteID(), sourceID: srcID, destinationID: dstID, enabled: true, gain: 1.0)

        let initialSnapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src],
            destinations: [dst],
            routes: [route],
            graph: RoutingGraph(),
            execution: .active
        )

        let mockEngine = MockMixerEngine(initialSnapshot: initialSnapshot)
        let vm = MixerViewModel(engine: mockEngine)
        await vm.refresh()

        #expect(vm.destinations.first?.isAvailable == true)

        // Step 1: Disconnect device (Gate 10)
        dst.availability = .unavailable(reason: .deviceDisconnected)
        let disconnectedSnapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 2),
            sources: [src],
            destinations: [dst],
            routes: [route], // Route preserved!
            graph: RoutingGraph(),
            execution: .degraded(reason: "deviceUnavailable")
        )
        await mockEngine.updateSnapshot(disconnectedSnapshot)
        await vm.refresh()

        #expect(vm.destinations.first?.isAvailable == false)
        #expect(vm.channels.first?.activeRoutes.count == 1) // Route intact!

        // Step 2: Reconnect device (Gate 11)
        dst.availability = .available
        let reconnectedSnapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 3),
            sources: [src],
            destinations: [dst],
            routes: [route],
            graph: RoutingGraph(),
            execution: .active
        )
        await mockEngine.updateSnapshot(reconnectedSnapshot)
        await vm.refresh()

        #expect(vm.destinations.first?.isAvailable == true)
        #expect(vm.channels.first?.activeRoutes.count == 1)
    }

    @Test("Gate 12: Process Termination and Relaunch Recovery")
    @MainActor
    func testProcessTerminationAndRelaunch() async {
        let srcID = SourceID()
        let dstID = DestinationID()

        var src = Source(id: srcID, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"), availability: .available)
        let dst = Destination(id: dstID, displayName: "Speakers", kind: .physicalOutput, availability: .available)
        let route = Route(id: RouteID(), sourceID: srcID, destinationID: dstID, enabled: true, gain: 1.0)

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

        #expect(vm.channels.first?.isAvailable == true)

        // Process exits
        src.availability = .unavailable(reason: .processTerminated)
        await mockEngine.updateSnapshot(AudioRouterSnapshot(
            revision: StateRevision(rawValue: 2),
            sources: [src],
            destinations: [dst],
            routes: [route],
            graph: RoutingGraph(),
            execution: .degraded(reason: "sourceUnavailable")
        ))
        await vm.refresh()

        #expect(vm.channels.first?.isAvailable == false)
        #expect(vm.channels.first?.activeRoutes.count == 1)

        // Process relaunches
        src.availability = .available
        await mockEngine.updateSnapshot(AudioRouterSnapshot(
            revision: StateRevision(rawValue: 3),
            sources: [src],
            destinations: [dst],
            routes: [route],
            graph: RoutingGraph(),
            execution: .active
        ))
        await vm.refresh()

        #expect(vm.channels.first?.isAvailable == true)
    }

    @Test("Decibel to Linear Mathematical Conversions")
    func testDecibelConversions() {
        #expect(MixerCommandAdapter.linearToDB(1.0) == 0.0)
        #expect(abs(MixerCommandAdapter.dbToLinear(0.0) - 1.0) < 0.001)

        let halfGainDB = MixerCommandAdapter.linearToDB(0.5)
        #expect(abs(halfGainDB - (-6.02)) < 0.1)
        #expect(abs(MixerCommandAdapter.dbToLinear(halfGainDB) - 0.5) < 0.01)

        #expect(MixerCommandAdapter.linearToDB(0.0) == -Float.infinity)
        #expect(MixerCommandAdapter.dbToLinear(-60.0) == 0.0)
        #expect(MixerCommandAdapter.dbToLinear(-Float.infinity) == 0.0)
    }
}
