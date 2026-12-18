import Testing
import Foundation
#if canImport(CoreAudio)
import CoreAudio
#endif
@testable import AudioRouterCore
@testable import AudioRouterPlatform

@Suite("Registry Lifecycle & Rebinding Tests")
struct RegistryLifecycleTests {

    @Test("Device logical preservation and UID rebinding model")
    func testDeviceRebindingModel() {
        let originalUID = DeviceUID("External-DAC-UID-12345")

        // 1. Initial connection: runtime objectID 101
        var record = DeviceRecord(
            uid: originalUID,
            objectID: 101,
            name: "USB HiFi DAC",
            manufacturer: "DAC Co",
            transportType: .usb,
            direction: .output,
            nominalSampleRate: 96000.0,
            isAlive: true
        )
        #expect(record.objectID == 101)
        #expect(record.isAlive == true)

        // 2. Disconnect: device becomes unavailable in HAL, but logical identity is preserved
        record.isAlive = false
        record.objectID = PlatformObjectHandle(audioObjectID: AudioObjectID(kAudioObjectUnknown))
        #expect(record.isAlive == false)
        #expect(record.uid == originalUID)

        // 3. Reconnect: coreaudiod assigns a new volatile runtime ID (e.g. 250)
        let newRuntimeID: PlatformObjectHandle = 250
        record.objectID = newRuntimeID
        record.isAlive = true

        #expect(record.uid == originalUID)
        #expect(record.objectID == 250)
        #expect(record.isAlive == true)
    }

    @Test("ProcessAudioState lifecycle transitions")
    func testProcessStateTransitions() {
        let objID: PlatformObjectHandle = 42
        var proc = ProcessRecord(processObjectID: objID, pid: 1234, bundleID: "com.spotify.client", isRunning: true)

        // While playing
        #expect(proc.state == .active)
        #expect(proc.isCapturable == true)

        // When paused
        proc.isRunning = false
        #expect(proc.state == .dormant)
        #expect(proc.isCapturable == true)

        // Application grouping
        let app = ApplicationIdentity(
            bundleID: "com.spotify.client",
            displayName: "Spotify",
            processInstances: [proc]
        )
        #expect(app.state == .dormant)
        #expect(app.isCapturable == true)

        let deadApp = ApplicationIdentity(
            bundleID: "com.spotify.client",
            displayName: "Spotify",
            processInstances: []
        )
        #expect(deadApp.state == .unavailable)
        #expect(deadApp.isCapturable == false)
    }
}
