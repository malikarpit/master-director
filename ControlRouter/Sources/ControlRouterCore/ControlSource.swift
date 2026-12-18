import Foundation

/// Physical mechanical category of a hardware control element.
public enum PhysicalControlCategory: String, Sendable, Codable {
    case linearFader
    case motorizedFader
    case rotaryPotentiometer
    case endlessRotaryEncoder
    case tactileButton
    case velocitySensitivePad
    case lcdTouchstrip
    case analogJoystick
    case multiTouchTrackpad
    case keyboardShortcut
}

/// Underlying data transmission format expected from the control.
public enum SignalType: String, Sendable, Codable {
    case analogContinuous
    case bipolarContinuous
    case relativeDelta
    case momentaryDigital
    case toggleDigital
    case highRes14Bit
    case coordinate2D
}

/// Hardware physical transport medium.
public enum DeviceTransport: String, Sendable, Codable {
    case usbHID
    case bluetoothHID
    case coreMIDI
    case networkOSC
    case systemHook
    case virtual
}

/// Hardware control input source port description.
public struct ControlSource: Identifiable, Sendable, Equatable, Hashable {
    public let id: ControlPortID
    public let deviceId: DeviceID
    public let name: String
    public let physicalCategory: PhysicalControlCategory
    public let signalType: SignalType
    public let channelIndex: Int

    public init(
        id: ControlPortID,
        deviceId: DeviceID,
        name: String,
        physicalCategory: PhysicalControlCategory,
        signalType: SignalType,
        channelIndex: Int = 0
    ) {
        self.id = id
        self.deviceId = deviceId
        self.name = name
        self.physicalCategory = physicalCategory
        self.signalType = signalType
        self.channelIndex = channelIndex
    }
}

/// Comprehensive hardware device descriptor encapsulating all exposed ports.
public struct DeviceDescriptor: Identifiable, Sendable, Equatable {
    public let id: DeviceID
    public let name: String
    public let manufacturer: String
    public let transport: DeviceTransport
    public let ports: [ControlSource]

    public init(
        id: DeviceID,
        name: String,
        manufacturer: String,
        transport: DeviceTransport,
        ports: [ControlSource]
    ) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.transport = transport
        self.ports = ports
    }
}
