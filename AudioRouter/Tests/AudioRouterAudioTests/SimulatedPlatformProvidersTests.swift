import Testing
import Foundation
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("Simulated Platform Providers & Failure Injection Tests")
struct SimulatedPlatformProvidersTests {

    // MARK: - Device Provider Tests

    @Test("Device Hotplug and Observation: Emits updates on attach, detach, and clock reconfiguration")
    func testDeviceHotplugAndObservation() async throws {
        let devProvider = SimulatedDeviceProvider()
        let stream = await devProvider.observeDevices()
        var iterator = stream.makeAsyncIterator()

        // 1. Initial empty state
        let initial = try #require(await iterator.next())
        #expect(initial.isEmpty)

        // 2. Attach Built-In Speaker
        let speaker = DeviceRecord(
            uid: "MacBookSpeakerUID",
            objectID: 101,
            name: "MacBook Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            isAlive: true
        )
        devProvider.attachDevice(speaker)

        let afterAttach = try #require(await iterator.next())
        #expect(afterAttach.count == 1)
        #expect(afterAttach.first?.uid == speaker.uid)
        #expect(await devProvider.defaultOutputDeviceUID() == speaker.uid)

        // 3. Configure Clock Domain
        devProvider.configureClock(uid: speaker.uid, sampleRate: 96000.0, channelCount: 4)
        let afterClock = try #require(await iterator.next())
        let updatedSpeaker = try #require(afterClock.first(where: { $0.uid == speaker.uid }))
        #expect(updatedSpeaker.nominalSampleRate == 96000.0)
        #expect(updatedSpeaker.outputChannelCount == 4)

        // 4. Detach Device
        devProvider.detachDevice(uid: speaker.uid)
        let afterDetach = try #require(await iterator.next())
        #expect(afterDetach.isEmpty)
    }

    @Test("Device Alive State Toggling: Simulates hardware stalls and sleep modes")
    func testDeviceAliveStateToggling() async throws {
        let speaker = DeviceRecord(
            uid: "MacBookSpeakerUID",
            objectID: 101,
            name: "MacBook Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2,
            isAlive: true
        )
        let devProvider = SimulatedDeviceProvider(initialDevices: [speaker])

        #expect(await devProvider.currentDevices().first?.isAlive == true)

        // Simulate device stall / sleep
        devProvider.setDeviceAlive(uid: speaker.uid, isAlive: false)
        #expect(await devProvider.currentDevices().first?.isAlive == false)

        // Re-awaken device
        devProvider.setDeviceAlive(uid: speaker.uid, isAlive: true)
        #expect(await devProvider.currentDevices().first?.isAlive == true)
    }

    // MARK: - Process Provider Tests

    @Test("Process Lifecycle & PID Rebinding: Handles launch, crash, and restart with new PID")
    func testProcessLifecycleAndPIDRebinding() async throws {
        let procProvider = SimulatedProcessProvider()
        let stream = await procProvider.observeProcesses()
        var iterator = stream.makeAsyncIterator()

        let initial = try #require(await iterator.next())
        #expect(initial.isEmpty)

        // 1. Launch Spotify (PID 2001)
        procProvider.launchApplication(
            bundleID: "com.spotify.client",
            displayName: "Spotify",
            pid: 2001,
            objectID: 501
        )
        let afterLaunch = try #require(await iterator.next())
        #expect(afterLaunch.count == 1)
        #expect(afterLaunch.first?.pid == 2001)

        let app = try #require(await procProvider.applications().first)
        #expect(app.displayName == "Spotify")
        #expect(app.bundleID.rawValue == "com.spotify.client")

        // 2. Terminate Spotify (Process Crash / Exit)
        procProvider.terminateApplication(bundleID: "com.spotify.client")
        let afterTerminate = try #require(await iterator.next())
        #expect(afterTerminate.isEmpty)
        #expect(await procProvider.applications().isEmpty)

        // 3. Relaunch Spotify with new PID 3050 (PID Rebinding)
        procProvider.relaunchApplication(bundleID: "com.spotify.client", newPID: 3050, newObjectID: 601)
        let afterRelaunch = try #require(await iterator.next())
        #expect(afterRelaunch.count == 1)
        #expect(afterRelaunch.first?.pid == 3050)

        let relaunchedApp = try #require(await procProvider.applications().first)
        #expect(relaunchedApp.processInstances.first?.pid == 3050)
    }

    // MARK: - Capture Provider Tests

    @Test("Capture Provider: Allocates unique handles and prevents tap resource leaks")
    func testCaptureProviderLifecycle() async throws {
        let capProvider = SimulatedCaptureProvider()

        #expect(capProvider.activeTapCount == 0)

        // Create tap 1
        let tap1 = try await capProvider.createTap(processObjectID: 501, name: "Tap1", muteSource: true)
        #expect(capProvider.activeTapCount == 1)
        #expect(capProvider.isTapActive(tap1) == true)

        // Create tap 2
        let tap2 = try await capProvider.createTap(processObjectID: 502, name: "Tap2", muteSource: false)
        #expect(capProvider.activeTapCount == 2)
        #expect(tap1.tapObjectID != tap2.tapObjectID)

        // Destroy tap 1
        try await capProvider.destroyTap(tap1)
        #expect(capProvider.activeTapCount == 1)
        #expect(capProvider.isTapActive(tap1) == false)
        #expect(capProvider.isTapActive(tap2) == true)

        // Teardown all
        capProvider.destroyAll()
        #expect(capProvider.activeTapCount == 0)
    }

    // MARK: - Systematic Failure Injection Tests

    @Test("Failure Injection: Intercepts and triggers specific and wildcard failures")
    func testFailureInjection() async throws {
        let failures = SimulationFailureInjector()
        let capProvider = SimulatedCaptureProvider(failureInjector: failures)

        // 1. Injected specific tap failure
        await failures.inject(
            .tapCreation(processObjectID: 999),
            error: AudioRouterError.permissionDenied("Capture denied by policy")
        )

        // Normal PID succeeds
        let validTap = try await capProvider.createTap(processObjectID: 100, name: "OK", muteSource: true)
        #expect(capProvider.isTapActive(validTap))

        // Target PID fails
        do {
            _ = try await capProvider.createTap(processObjectID: 999, name: "Failing", muteSource: true)
            #expect(Bool(false), "Should have thrown injected error")
        } catch {
            #expect(error is AudioRouterError)
        }
        #expect(await failures.didTrigger(.tapCreation(processObjectID: 999)) == true)

        // 2. Wildcard failure: All taps fail
        await failures.inject(.tapCreation(processObjectID: nil), error: AudioRouterError.tapUIDUnavailable)
        do {
            _ = try await capProvider.createTap(processObjectID: 555, name: "Any", muteSource: true)
            #expect(Bool(false), "Wildcard failure should trigger")
        } catch {
            #expect(error is AudioRouterError)
        }
    }

    // MARK: - Environment & Engine Integration Tests

    @Test("Simulated Audio Environment: Drives DefaultAudioRouterEngine seamlessly with zero hardware")
    func testSimulatedEnvironmentEngineIntegration() async throws {
        let env = SimulatedAudioEnvironment.standardDesktop()
        let engine = env.makeEngine()

        await engine.start()

        let snap = await engine.snapshot()
        #expect(snap.sources.contains(where: { $0.displayName == "Music" }))
        #expect(snap.sources.contains(where: { $0.displayName == "Safari" }))
        #expect(snap.destinations.contains(where: { $0.displayName == "MacBook Speakers" }))
        #expect(snap.destinations.contains(where: { $0.displayName == "External Headphones" }))

        let music = try #require(snap.sources.first(where: { $0.displayName == "Music" }))
        let headphones = try #require(snap.destinations.first(where: { $0.displayName == "External Headphones" }))

        // Create route in simulated environment
        try await engine.send(.createRoute(CreateRouteCommand(
            sourceID: music.id,
            destinationID: headphones.id,
            gain: 1.0,
            balance: 0.0,
            enabled: true,
            channelMapping: .stereoDirect
        )))

        let postRouteSnap = await engine.snapshot()
        let routeID = try #require(postRouteSnap.routes.first?.id)
        #expect(postRouteSnap.routes.first?.actualState == .running)

        // Simulate physical unplug of Headphones
        env.devices.detachDevice(uid: DeviceUID("ExternalHeadphonesUID"))
        try await engine.send(.reconcilePlatformState)

        let postUnplugSnap = await engine.snapshot()
        let dormantRoute = try #require(postUnplugSnap.routes.first(where: { $0.id == routeID }))
        #expect(dormantRoute.desiredState == .active)
        #expect(dormantRoute.actualState == .unavailable)
        #expect(dormantRoute.failureReasonCode == .destinationDisconnected)
    }
}
