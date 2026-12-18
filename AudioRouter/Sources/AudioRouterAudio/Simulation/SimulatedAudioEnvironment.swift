import Foundation
import AudioRouterCore
import AudioRouterPlatform

/// Orchestrates an integrated, in-memory audio routing environment for deterministic testing.
///
/// Bundles `SimulatedDeviceProvider`, `SimulatedProcessProvider`, `SimulatedCaptureProvider`,
/// `SimulatedAudioRuntime`, and `SimulationFailureInjector` into a single cohesive test fixture.
public final class SimulatedAudioEnvironment: Sendable {
    public let devices: SimulatedDeviceProvider
    public let processes: SimulatedProcessProvider
    public let captures: SimulatedCaptureProvider
    public let runtime: SimulatedAudioRuntime
    public let failures: SimulationFailureInjector
    public let compiler: GraphCompiler
    public let eventBus: EventBus

    public init(
        devices: SimulatedDeviceProvider? = nil,
        processes: SimulatedProcessProvider? = nil,
        captures: SimulatedCaptureProvider? = nil,
        runtime: SimulatedAudioRuntime? = nil,
        failures: SimulationFailureInjector? = nil,
        compiler: GraphCompiler? = nil,
        eventBus: EventBus = EventBus()
    ) {
        let failureInjector = failures ?? SimulationFailureInjector()
        self.failures = failureInjector
        self.devices = devices ?? SimulatedDeviceProvider(failureInjector: failureInjector)
        self.processes = processes ?? SimulatedProcessProvider()
        self.captures = captures ?? SimulatedCaptureProvider(failureInjector: failureInjector)
        self.runtime = runtime ?? SimulatedAudioRuntime(failureInjector: failureInjector)
        self.compiler = compiler ?? GraphCompiler(interceptor: failureInjector)
        self.eventBus = eventBus
    }

    /// Creates a concrete production `DefaultAudioRouterEngine` wired entirely to this simulated environment.
    public func makeEngine() -> DefaultAudioRouterEngine {
        DefaultAudioRouterEngine(
            deviceProvider: devices,
            processProvider: processes,
            captureProvider: captures,
            runtime: runtime,
            compiler: compiler,
            eventBus: eventBus
        )
    }

    // ── Standard Environment Fixtures ──

    /// Standard desktop simulation pre-populated with built-in speakers, headphones, and two audio apps.
    public static func standardDesktop() -> SimulatedAudioEnvironment {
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
        let headphones = DeviceRecord(
            uid: "ExternalHeadphonesUID",
            objectID: 102,
            name: "External Headphones",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 44100.0,
            outputChannelCount: 2,
            isAlive: true
        )

        let failureInjector = SimulationFailureInjector()
        let devProvider = SimulatedDeviceProvider(
            initialDevices: [speaker, headphones],
            defaultUID: speaker.uid,
            failureInjector: failureInjector
        )

        let musicProc = ProcessRecord(
            processObjectID: 201,
            pid: 1001,
            bundleID: BundleID("com.apple.Music"),
            isRunning: true
        )
        let safariProc = ProcessRecord(
            processObjectID: 202,
            pid: 1002,
            bundleID: BundleID("com.apple.Safari"),
            isRunning: true
        )

        let musicApp = ApplicationIdentity(
            bundleID: BundleID("com.apple.Music"),
            displayName: "Music",
            processInstances: [musicProc]
        )
        let safariApp = ApplicationIdentity(
            bundleID: BundleID("com.apple.Safari"),
            displayName: "Safari",
            processInstances: [safariProc]
        )

        let procProvider = SimulatedProcessProvider(initialApplications: [musicApp, safariApp])
        let capProvider = SimulatedCaptureProvider(failureInjector: failureInjector)
        let simRuntime = SimulatedAudioRuntime(sampleRate: 48000.0, bufferSize: 512, failureInjector: failureInjector)

        return SimulatedAudioEnvironment(
            devices: devProvider,
            processes: procProvider,
            captures: capProvider,
            runtime: simRuntime,
            failures: failureInjector,
            compiler: GraphCompiler(interceptor: failureInjector)
        )
    }

    /// Multichannel studio environment pre-populated with a 5.1 surround interface and DAW application.
    public static func proSurround() -> SimulatedAudioEnvironment {
        let surroundInterface = DeviceRecord(
            uid: "ProAudioInterface51UID",
            objectID: 301,
            name: "Studio 5.1 Interface",
            manufacturer: "AudioRouter Pro",
            transportType: .pci,
            direction: .output,
            nominalSampleRate: 96000.0,
            outputChannelCount: 6,
            isAlive: true
        )

        let failureInjector = SimulationFailureInjector()
        let devProvider = SimulatedDeviceProvider(
            initialDevices: [surroundInterface],
            defaultUID: surroundInterface.uid,
            failureInjector: failureInjector
        )

        let dawProc = ProcessRecord(
            processObjectID: 401,
            pid: 3001,
            bundleID: BundleID("com.apple.logic10"),
            isRunning: true
        )
        let dawApp = ApplicationIdentity(
            bundleID: BundleID("com.apple.logic10"),
            displayName: "Logic Pro",
            processInstances: [dawProc]
        )

        let procProvider = SimulatedProcessProvider(initialApplications: [dawApp])
        let capProvider = SimulatedCaptureProvider(failureInjector: failureInjector)
        let simRuntime = SimulatedAudioRuntime(sampleRate: 96000.0, bufferSize: 256, failureInjector: failureInjector)

        return SimulatedAudioEnvironment(
            devices: devProvider,
            processes: procProvider,
            captures: capProvider,
            runtime: simRuntime,
            failures: failureInjector,
            compiler: GraphCompiler(interceptor: failureInjector)
        )
    }
}
