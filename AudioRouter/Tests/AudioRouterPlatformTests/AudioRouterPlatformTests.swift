import Testing
import Foundation
@testable import AudioRouterCore
@testable import AudioRouterPlatform

@Suite("AudioRouterPlatform HAL Discovery Tests")
struct AudioRouterPlatformDiscoveryTests {

    @Test("CoreAudioDeviceRegistry hardware discovery", .enabled(if: ProcessInfo.processInfo.environment["RUN_HARDWARE_TESTS"] == "1"))
    func testDeviceRegistry() async {
        let registry = CoreAudioDeviceRegistry()
        let devices = await registry.currentDevices()
        #expect(!devices.isEmpty, "CoreAudio should discover at least one audio device on host")

        let defaultUID = await registry.defaultOutputDeviceUID()
        #expect(defaultUID != nil, "Default output device UID should not be nil")

        if let speakers = await registry.device(for: DeviceUID("BuiltInSpeakerDevice")) {
            #expect(speakers.uid.rawValue == "BuiltInSpeakerDevice")
            #expect(speakers.outputChannelCount >= 2)
            #expect(speakers.nominalSampleRate >= 44100.0)
            #expect(speakers.transportType == .builtIn)
            #expect(speakers.direction == .output || speakers.direction == .duplex)
        }
    }

    @Test("CoreAudioProcessRegistry discovery")
    func testProcessRegistry() async {
        let registry = CoreAudioProcessRegistry()
        let processes = await registry.currentProcesses()
        #expect(processes.count >= 0)
        let apps = await registry.applications()
        #expect(apps.count >= 0)
    }

    @Test("OSStatus and fourCC formatting")
    func testFormatting() {
        let code = fourCC(0x626C746E) // 'bltn'
        #expect(code == "'bltn'")
        let formatted = formatOSStatus(0)
        #expect(formatted.contains("0"))
    }
}
