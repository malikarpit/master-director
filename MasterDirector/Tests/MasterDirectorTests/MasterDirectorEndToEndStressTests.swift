import XCTest
@testable import AudioRouterCore
@testable import VisualRouterCore
@testable import ControlRouterCore
@testable import StreamRouterCore
@testable import MasterDirectorConduits
@testable import MasterDirectorClock
@testable import MasterDirectorEngine

final class MasterDirectorEndToEndStressTests: XCTestCase {
    func testMasterDirectorFullStudioLifecycle() async throws {
        let engine = DefaultMasterDirectorEngine(enableHardwareTaps: false)

        var isRunning = await engine.isRunning
        XCTAssertFalse(isRunning)

        // 1. Boot up master studio broadcast
        try await engine.startStudio(profile: .livePodcastStream)
        isRunning = await engine.isRunning
        XCTAssertTrue(isRunning)

        let profile = await engine.activeProfile
        XCTAssertEqual(profile?.id, "live-podcast-stream")

        // 2. Modulate cross-engine audio and visual parameters
        await engine.setMasterAudioGain(gain: 0.9)
        await engine.setVisualFilterParam(param: "exposure", value: 0.5)

        // 3. Dispatch coordinated studio macro
        try await engine.dispatchMacro(macroId: "cut_camera_1")

        // 4. Verify aggregated cross-engine telemetry
        let telemetry = await engine.currentTelemetry()
        XCTAssertTrue(telemetry.isBroadcasting)
        XCTAssertEqual(telemetry.streamActiveDestinationsCount, 3) // RTMP, WebRTC, NDI
        XCTAssertEqual(telemetry.visualExposureEV, 0.0) // 0.5 normalized -> 0.0 EV
        XCTAssertTrue(telemetry.isProgramTally)

        // 5. Trigger Studio Panic sequence
        await engine.triggerEmergencyPanic()
        let panicTelemetry = await engine.currentTelemetry()
        XCTAssertTrue(panicTelemetry.isPanicActive)

        // 6. Graceful studio shutdown
        try await engine.stopStudio()
        let finalRunning = await engine.isRunning
        XCTAssertFalse(finalRunning)
    }

    func testAudioConduitToTelemetryIntegration() async throws {
        let engine = DefaultMasterDirectorEngine(enableHardwareTaps: false)
        try await engine.startStudio(profile: .cinema4KMaster)

        // Push 512 samples into SPSC conduit
        let samples = [Float](repeating: 0.1, count: 512)
        let success = samples.withUnsafeBufferPointer { ptr in
            engine.audioConduit.writeAudioSamples(samples: ptr.baseAddress!, count: 512)
        }
        XCTAssertTrue(success)

        let telemetry = await engine.currentTelemetry()
        XCTAssertGreaterThan(telemetry.audioRingBufferSaturation, 0.0)
        XCTAssertEqual(telemetry.audioXRunCount, 0)

        try await engine.stopStudio()
    }
}
