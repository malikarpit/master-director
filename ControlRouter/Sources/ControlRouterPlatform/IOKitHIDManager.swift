import Foundation
import IOKit
import IOKit.hid
import ControlRouterCore

/// Low-level IOKit HID driver enumerating raw USB and Bluetooth input devices and intercepting raw report packets.
public final class IOKitHIDManager: @unchecked Sendable {
    public var onSignal: ((ControlPortID, ControlSignal) -> Void)?
    public var onDeviceConnected: ((DeviceDescriptor) -> Void)?
    public var onDeviceDisconnected: ((DeviceID) -> Void)?

    private var hidManager: IOHIDManager?
    private let lock = NSLock()
    private var isRunning: Bool = false
    private var knownDevices: [IOHIDDevice: DeviceID] = [:]

    public init() {}

    deinit {
        stop()
    }

    /// Starts the IOHIDManager and registers matching criteria for all relevant HID usage pages.
    public func start() {
        lock.lock()
        defer { lock.unlock() }

        guard !isRunning else { return }

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.hidManager = manager

        // Match Generic Desktop (Gamepads, Joysticks, Dials, Mice, Keyboards) & Consumer controls
        let criteria: [[String: Any]] = [
            [kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop],
            [kIOHIDDeviceUsagePageKey as String: kHIDPage_Consumer],
            [kIOHIDDeviceUsagePageKey as String: kHIDPage_Digitizer]
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, criteria as CFArray)

        let context = Unmanaged.passUnretained(self).toOpaque()

        // 1. Device Match Callback
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, result, sender, device in
            guard let context = context else { return }
            let this = Unmanaged<IOKitHIDManager>.fromOpaque(context).takeUnretainedValue()
            this.handleDeviceAttached(device: device)
        }, context)

        // 2. Device Removal Callback
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, result, sender, device in
            guard let context = context else { return }
            let this = Unmanaged<IOKitHIDManager>.fromOpaque(context).takeUnretainedValue()
            this.handleDeviceRemoved(device: device)
        }, context)

        // 3. Raw Value Callback
        IOHIDManagerRegisterInputValueCallback(manager, { context, result, sender, value in
            guard let context = context else { return }
            let this = Unmanaged<IOKitHIDManager>.fromOpaque(context).takeUnretainedValue()
            this.handleValueReceived(value: value)
        }, context)

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let openStatus = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if openStatus == kIOReturnSuccess {
            isRunning = true
        }
    }

    /// Stops the IOHIDManager and removes callbacks.
    public func stop() {
        lock.lock()
        defer { lock.unlock() }

        guard isRunning, let manager = hidManager else { return }
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        self.hidManager = nil
        self.isRunning = false
        self.knownDevices.removeAll()
    }

    // MARK: - Internal Callbacks

    private func handleDeviceAttached(device: IOHIDDevice) {
        let product = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "Generic HID Device"
        let manufacturer = (IOHIDDeviceGetProperty(device, kIOHIDManufacturerKey as CFString) as? String) ?? "Unknown Manufacturer"
        let primaryUsagePage = (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsagePageKey as CFString) as? Int) ?? 0
        let primaryUsage = (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? Int) ?? 0

        let deviceId = DeviceID("hid-\(product.replacingOccurrences(of: " ", with: "-").lowercased())-\(primaryUsagePage)-\(primaryUsage)")

        lock.lock()
        knownDevices[device] = deviceId
        lock.unlock()

        let descriptor = DeviceDescriptor(
            id: deviceId,
            name: product,
            manufacturer: manufacturer,
            transport: .usbHID,
            ports: [
                ControlSource(
                    id: ControlPortID("\(deviceId.rawValue)-axis-x"),
                    deviceId: deviceId,
                    name: "X Axis / Dial",
                    physicalCategory: .rotaryPotentiometer,
                    signalType: .analogContinuous
                ),
                ControlSource(
                    id: ControlPortID("\(deviceId.rawValue)-btn-1"),
                    deviceId: deviceId,
                    name: "Primary Trigger",
                    physicalCategory: .tactileButton,
                    signalType: .momentaryDigital
                )
            ]
        )

        onDeviceConnected?(descriptor)
    }

    private func handleDeviceRemoved(device: IOHIDDevice) {
        lock.lock()
        let deviceId = knownDevices.removeValue(forKey: device)
        lock.unlock()

        if let id = deviceId {
            onDeviceDisconnected?(id)
        }
    }

    private func handleValueReceived(value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let usagePage = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)

        // Filter non-actionable elements
        guard usagePage == kHIDPage_GenericDesktop || usagePage == kHIDPage_Button || usagePage == kHIDPage_Consumer else {
            return
        }

        let intValue = IOHIDValueGetIntegerValue(value)
        let minVal = IOHIDElementGetLogicalMin(element)
        let maxVal = IOHIDElementGetLogicalMax(element)

        let portId = ControlPortID("hid-p\(usagePage)-u\(usage)")

        if usagePage == kHIDPage_Button {
            let isPressed = intValue != 0
            onSignal?(portId, .digital(isPressed))
        } else {
            let range = Double(max(1, maxVal - minVal))
            let normalized = Float(max(0.0, min(1.0, Double(intValue - minVal) / range)))
            onSignal?(portId, .continuous(normalized))
        }
    }
}
