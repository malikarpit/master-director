import Testing
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterAudio

@Suite("Native Route Format Guard Tests")
struct NativeRouteExecutorFormatTests {
    @Test("Rejects native routes with invalid format metadata")
    func rejectsUnsupportedNativeFormat() async {
        let device = DeviceRecord(
            uid: "BuiltInSpeakerDevice",
            objectID: 101,
            name: "Speakers",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            direction: .output,
            nominalSampleRate: 48000.0,
            outputChannelCount: 2
        )
        let executor = NativeRouteExecutor(
            routeID: RouteID(),
            processObjectID: 202,
            outputDevice: device,
            sourceFormat: AudioFormatDescriptor(sampleRate: 0.0, channelCount: 2),
            configuration: RouteConfiguration(),
            tapManager: ProcessTapManager(),
            aggregateManager: AggregateDeviceManager()
        )

        do {
            try await executor.start()
            Issue.record("Native executor should reject invalid format metadata")
        } catch let error as AudioRouterError {
            guard case .unsupportedCapability = error else {
                Issue.record("Unexpected native format error: \(error)")
                return
            }
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }
}
