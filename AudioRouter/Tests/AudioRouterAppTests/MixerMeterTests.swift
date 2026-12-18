import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterUI

@Suite("Mixer Metering & Telemetry Isolation Tests")
struct MixerMeterTests {

    @Test("Gate 9: Meter Telemetry Isolation")
    @MainActor
    func testMeterTelemetryIsolation() async {
        let routeID = RouteID()
        let srcID = SourceID()
        let dstID = DestinationID()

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
        await vm.start()

        let initialChannels = vm.channels
        #expect(initialChannels.count == 1)

        // Yield multiple high-frequency meter updates
        let val1 = MeterValue(peakLinear: 0.85, rmsLinear: 0.45)
        let meterSnap1 = MeterSnapshot(routeMeters: [routeID: val1])
        await mockEngine.yieldMeter(meterSnap1)

        // Small delay to let async task consume stream
        try? await Task.sleep(nanoseconds: 20_000_000)

        #expect(vm.telemetry.level(for: routeID) == 0.85)
        #expect(vm.telemetry.level(for: dstID) == 0.85)

        // Structural channels array identity must not change!
        #expect(vm.channels == initialChannels)

        // Yield a second meter update
        let val2 = MeterValue(peakLinear: 0.40, rmsLinear: 0.20)
        let meterSnap2 = MeterSnapshot(routeMeters: [routeID: val2])
        await mockEngine.yieldMeter(meterSnap2)

        try? await Task.sleep(nanoseconds: 20_000_000)

        #expect(vm.telemetry.level(for: routeID) == 0.40)
        #expect(vm.channels == initialChannels)

        vm.stop()
    }

    @Test("Gate 14: On-Demand Telemetry Lifecycle (No Polling Loop)")
    @MainActor
    func testOnDemandTelemetryLifecycle() async {
        let mockEngine = MockMixerEngine()
        let vm = MixerViewModel(engine: mockEngine)

        // Before start, telemetry is clear
        #expect(vm.telemetry.routeLevels.isEmpty)

        await vm.start()

        // Yield while active
        let rID = RouteID()
        let val = MeterValue(peakLinear: 0.75)
        await mockEngine.yieldMeter(MeterSnapshot(routeMeters: [rID: val]))

        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(vm.telemetry.level(for: rID) == 0.75)

        // When stopped (e.g. window closed), tasks are cancelled and telemetry cleared
        vm.stop()
        #expect(vm.telemetry.routeLevels.isEmpty)
    }
}
