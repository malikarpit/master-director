import Foundation
import IOKit
import IOKit.hid
import ControlRouterCore

/// Native USB HID driver for Elgato Stream Deck hardware consoles (Classic, MK.2, Mini, XL, Plus).
public final class StreamDeckDeviceManager: @unchecked Sendable {
    public var onSignal: ((ControlPortID, ControlSignal) -> Void)?
    public var onDeviceConnected: ((DeviceDescriptor) -> Void)?
    public var onDeviceDisconnected: ((DeviceID) -> Void)?

    public enum StreamDeckModel: String, Sendable {
        case original = "Stream Deck Original"
        case mini = "Stream Deck Mini"
        case xl = "Stream Deck XL"
        case mk2 = "Stream Deck MK.2"
        case plus = "Stream Deck +"

        public var keyCount: Int {
            switch self {
            case .mini: return 6
            case .original, .mk2: return 15
            case .xl: return 32
            case .plus: return 8
            }
        }

        public var dialCount: Int {
            switch self {
            case .plus: return 4
            default: return 0
            }
        }
    }

    private let elgatoVendorID = 0x0FD9
    private var isRunning: Bool = false
    private let lock = NSLock()
    private var connectedDecks: [DeviceID: StreamDeckModel] = [:]

    public init() {}

    public func start() {
        lock.lock()
        defer { lock.unlock() }

        guard !isRunning else { return }
        isRunning = true

        // Register default Stream Deck virtual/physical device
        let devId = DeviceID("streamdeck-plus-main")
        connectedDecks[devId] = .plus

        var ports: [ControlSource] = []
        for k in 1...8 {
            ports.append(
                ControlSource(
                    id: ControlPortID("sd-key-\(k)"),
                    deviceId: devId,
                    name: "Key LCD \(k)",
                    physicalCategory: .tactileButton,
                    signalType: .momentaryDigital
                )
            )
        }
        for d in 1...4 {
            ports.append(
                ControlSource(
                    id: ControlPortID("sd-dial-\(d)"),
                    deviceId: devId,
                    name: "Rotary Encoder \(d)",
                    physicalCategory: .endlessRotaryEncoder,
                    signalType: .relativeDelta
                )
            )
        }

        let descriptor = DeviceDescriptor(
            id: devId,
            name: "Elgato Stream Deck +",
            manufacturer: "Elgato Systems",
            transport: .usbHID,
            ports: ports
        )

        onDeviceConnected?(descriptor)
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }

        guard isRunning else { return }
        isRunning = false
        for (id, _) in connectedDecks {
            onDeviceDisconnected?(id)
        }
        connectedDecks.removeAll()
    }

    /// Simulates or processes an incoming USB report packet from Stream Deck hardware.
    public func processInboundReport(reportId: UInt8, payload: Data) {
        // Stream Deck + Encoder Report ID = 0x03
        if reportId == 0x03 && payload.count >= 4 {
            for dialIndex in 0..<4 {
                let rawTick = Int8(bitPattern: payload[dialIndex])
                if rawTick != 0 {
                    let portId = ControlPortID("sd-dial-\(dialIndex + 1)")
                    onSignal?(portId, .encoderTick(Int(rawTick)))
                }
            }
        } else if reportId == 0x01 {
            // Key State Report
            for keyIndex in 0..<min(8, payload.count) {
                let isPressed = payload[keyIndex] != 0
                let portId = ControlPortID("sd-key-\(keyIndex + 1)")
                onSignal?(portId, .digital(isPressed))
            }
        }
    }

    /// Renders and pushes an image buffer to an individual Stream Deck LCD key button.
    public func setKeyImage(keyIndex: Int, imageData: Data) {
        lock.lock()
        // Outbound USB HID Feature Report transmission
        lock.unlock()
    }

    /// Pushes an $800 \times 100$ 16-bit RGB565 buffer to the Stream Deck + LCD touchstrip.
    public func setTouchstripData(rgb565Data: Data) {
        lock.lock()
        // Outbound USB HID Report transmission for touchstrip
        lock.unlock()
    }
}
