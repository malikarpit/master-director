import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterUI

@Suite("M13 Graph Lifecycle, Recovery & Performance Tests")
struct GraphLifecycleTests {

    @Test("Gate 14: Device Disconnect and Recovery in Graph View")
    @MainActor
    func testDeviceDisconnectAndRecovery() async {
        let srcID = SourceID()
        let dstID = DestinationID()
        let routeID = RouteID()

        let src = Source(id: srcID, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"))
        var dst = Destination(id: dstID, displayName: "AirPods", kind: .physicalOutput, availability: .available)
        let route = Route(id: routeID, sourceID: srcID, destinationID: dstID)

        let initialSnapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src],
            destinations: [dst],
            routes: [route],
            graph: RoutingGraph(),
            execution: .active
        )

        let mockEngine = MockMixerEngine(initialSnapshot: initialSnapshot)
        let vm = GraphViewModel(engine: mockEngine)
        await vm.start()

        #expect(vm.nodes.first(where: { $0.destinationID == dstID })?.isAvailable == true)
        #expect(vm.connections.count == 1)
        #expect(vm.connections.first?.isDegraded == false)

        // 1. Device Disconnect (AirPods removed)
        dst.availability = .unavailable(reason: .deviceDisconnected)
        let disconnectedSnapshot = AudioRouterSnapshot(
            revision: StateRevision(rawValue: 2),
            sources: [src],
            destinations: [dst],
            routes: [route], // Route preserved!
            graph: RoutingGraph(),
            execution: .degraded(reason: "deviceDisconnected")
        )
        await mockEngine.updateSnapshot(disconnectedSnapshot)
        await vm.refresh()

        let dstNode = vm.nodes.first(where: { $0.destinationID == dstID })
        #expect(dstNode?.isAvailable == false)
        // Critical: Cable remains on canvas, marked degraded
        #expect(vm.connections.count == 1)
        #expect(vm.connections.first?.isDegraded == true)

        // 2. Device Reconnect (AirPods restored)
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

        let dstNodeRestored = vm.nodes.first(where: { $0.destinationID == dstID })
        #expect(dstNodeRestored?.isAvailable == true)
        #expect(vm.connections.count == 1)
        #expect(vm.connections.first?.isDegraded == false)

        vm.stop()
    }

    @Test("Gate 15: Process Termination and Relaunch Recovery in Graph View")
    @MainActor
    func testProcessTerminationAndRelaunch() async {
        let srcID = SourceID()
        let dstID = DestinationID()
        let routeID = RouteID()

        var src = Source(id: srcID, displayName: "Spotify", kind: .application, identity: SourceIdentity(bundleIdentifier: "com.spotify.client"), availability: .available)
        let dst = Destination(id: dstID, displayName: "Speakers", kind: .physicalOutput, availability: .available)
        let route = Route(id: routeID, sourceID: srcID, destinationID: dstID)

        let mockEngine = MockMixerEngine(initialSnapshot: AudioRouterSnapshot(
            revision: StateRevision(rawValue: 1),
            sources: [src],
            destinations: [dst],
            routes: [route],
            graph: RoutingGraph(),
            execution: .active
        ))

        let vm = GraphViewModel(engine: mockEngine)
        await vm.start()

        #expect(vm.nodes.first(where: { $0.sourceID == srcID })?.isAvailable == true)

        // 1. Process quits
        src.availability = .unavailable(reason: .processTerminated)
        await mockEngine.updateSnapshot(AudioRouterSnapshot(
            revision: StateRevision(rawValue: 2),
            sources: [src],
            destinations: [dst],
            routes: [route],
            graph: RoutingGraph(),
            execution: .degraded(reason: "processTerminated")
        ))
        await vm.refresh()

        let srcNodeTerminated = vm.nodes.first(where: { $0.sourceID == srcID })
        #expect(srcNodeTerminated?.isAvailable == false)
        #expect(vm.connections.count == 1)
        #expect(vm.connections.first?.isDegraded == true)

        // 2. Process relaunches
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

        let srcNodeRestored = vm.nodes.first(where: { $0.sourceID == srcID })
        #expect(srcNodeRestored?.isAvailable == true)
        #expect(vm.connections.first?.isDegraded == false)

        vm.stop()
    }

    @Test("Gate 16: Telemetry Isolation Does Not Mutate Graph Layout")
    @MainActor
    func testTelemetryIsolation() async {
        let mockEngine = MockMixerEngine()
        let vm = GraphViewModel(engine: mockEngine)
        await vm.start()

        let customPoint = GraphPoint(x: 350, y: 450)
        let nodeID = NodeID()
        vm.updateNodePosition(nodeID: nodeID, position: customPoint)

        // Yield meter updates
        let rID = RouteID()
        mockEngine.yieldMeter(MeterSnapshot(routeMeters: [rID: MeterValue(peakLinear: 0.9)]))

        try? await Task.sleep(nanoseconds: 20_000_000)

        // Layout position must remain completely unaltered by telemetry
        #expect(vm.layout.positions[nodeID] == customPoint)

        vm.stop()
    }

    @Test("Gate 17: 60 FPS Viewport Pan/Zoom Benchmark (< 1.0ms per frame)")
    func testViewportBenchmark() {
        var viewport = GraphViewportState(offset: CGSize(width: 100, height: 100), scale: 1.0)
        let points = (0..<100).map { i in
            GraphPoint(x: Double(i * 10), y: Double(i * 5))
        }

        let start = DispatchTime.now()
        let iterations = 1000

        for _ in 0..<iterations {
            for pt in points {
                let screen = viewport.toScreen(graphPoint: pt)
                _ = viewport.toGraph(screenPoint: screen)
            }
            viewport.offset.width += 0.5
            viewport.scale = min(viewport.scale + 0.001, 2.0)
        }

        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000.0
        let timePerFrame = elapsed / Double(iterations)

        print("Benchmark: 100-node viewport frame calculation took \(String(format: "%.4f", timePerFrame)) ms")
        #expect(timePerFrame < 1.0)
    }
}
