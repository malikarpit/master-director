import Foundation

/// Audio device hardware transport classification.
public enum TransportType: String, Codable, Sendable {
    case builtIn        // kAudioDeviceTransportTypeBuiltIn
    case usb            // kAudioDeviceTransportTypeUSB
    case bluetooth      // kAudioDeviceTransportTypeBluetooth
    case bluetoothLE    // kAudioDeviceTransportTypeBluetoothLE
    case virtual        // kAudioDeviceTransportTypeVirtual
    case aggregate      // kAudioDeviceTransportTypeAggregate
    case thunderbolt    // kAudioDeviceTransportTypeThunderbolt
    case firewire       // kAudioDeviceTransportTypeFireWire
    case displayPort    // kAudioDeviceTransportTypeDisplayPort
    case hdmi           // kAudioDeviceTransportTypeHDMI
    case pci            // kAudioDeviceTransportTypePCI
    case airPlay        // kAudioDeviceTransportTypeAirPlay
    case avb            // kAudioDeviceTransportTypeAVB
    case unknown
}
