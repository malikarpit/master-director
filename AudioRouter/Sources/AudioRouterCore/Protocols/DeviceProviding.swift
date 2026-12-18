import Foundation

/// Abstracts device discovery and observation.
/// Core depends on this protocol; Platform implements it via Core Audio HAL.
public protocol DeviceProviding: Sendable {
    /// Stream of device snapshots — emits on initial subscription and every HAL notification.
    func observeDevices() async -> AsyncStream<[DeviceRecord]>

    /// Current device snapshot.
    func currentDevices() async -> [DeviceRecord]

    /// Find a specific device by UID.
    func device(for uid: DeviceUID) async -> DeviceRecord?

    /// The system default output device UID.
    func defaultOutputDeviceUID() async -> DeviceUID?
}
