import Foundation
import CoreMIDI
import ControlRouterCore

/// Bidirectional CoreMIDI engine interfacing with hardware MIDI controllers, Mackie MCU motorized faders, and V-Pots.
public final class CoreMIDIManager: @unchecked Sendable {
    public var onSignal: ((ControlPortID, ControlSignal) -> Void)?
    public var onDeviceConnected: ((DeviceDescriptor) -> Void)?
    public var onDeviceDisconnected: ((DeviceID) -> Void)?

    private var midiClient = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var outputPort = MIDIPortRef()
    private let lock = NSLock()
    private var isRunning: Bool = false

    public init() {}

    deinit {
        stop()
    }

    /// Starts CoreMIDI client, attaches input and output ports, and enumerates all connected MIDI endpoints.
    public func start() {
        lock.lock()
        defer { lock.unlock() }

        guard !isRunning else { return }

        let clientName = "ControlRouterMIDIClient" as CFString
        let status = MIDIClientCreateWithBlock(clientName, &midiClient) { [weak self] notificationPtr in
            self?.handleMIDINotification(notification: notificationPtr.pointee)
        }

        guard status == noErr else { return }

        // Create Input Port
        let inPortName = "ControlRouterInputPort" as CFString
        MIDIInputPortCreateWithProtocol(
            midiClient,
            inPortName,
            ._1_0,
            &inputPort
        ) { [weak self] eventListPtr, srcConnRefCon in
            self?.handleMIDIEventList(eventList: eventListPtr.pointee)
        }

        // Create Output Port for Motorized Fader & LED Feedback
        let outPortName = "ControlRouterOutputPort" as CFString
        MIDIOutputPortCreate(midiClient, outPortName, &outputPort)

        connectAllExistingSources()
        isRunning = true
    }

    /// Stops the CoreMIDI client and disposes ports.
    public func stop() {
        lock.lock()
        defer { lock.unlock() }

        guard isRunning else { return }
        if inputPort != 0 { MIDIPortDispose(inputPort) }
        if outputPort != 0 { MIDIPortDispose(outputPort) }
        if midiClient != 0 { MIDIClientDispose(midiClient) }
        inputPort = 0
        outputPort = 0
        midiClient = 0
        isRunning = false
    }

    /// Connects to all available hardware MIDI sources currently attached to macOS.
    public func connectAllExistingSources() {
        let sourceCount = MIDIGetNumberOfSources()
        for i in 0..<sourceCount {
            let src = MIDIGetSource(i)
            MIDIPortConnectSource(inputPort, src, nil)

            var nameUnmanaged: Unmanaged<CFString>?
            MIDIObjectGetStringProperty(src, kMIDIPropertyName, &nameUnmanaged)
            let srcName = (nameUnmanaged?.takeRetainedValue() as String?) ?? "MIDI Source \(i)"

            var uniqueID: Int32 = 0
            MIDIObjectGetIntegerProperty(src, kMIDIPropertyUniqueID, &uniqueID)
            let devId = DeviceID("midi-dev-\(uniqueID != 0 ? uniqueID : Int32(i))")

            let descriptor = DeviceDescriptor(
                id: devId,
                name: srcName,
                manufacturer: "CoreMIDI Hardware",
                transport: .coreMIDI,
                ports: (1...8).map { ch in
                    ControlSource(
                        id: ControlPortID("midi-fader-\(ch)"),
                        deviceId: devId,
                        name: "Motorized Fader \(ch)",
                        physicalCategory: .motorizedFader,
                        signalType: .highRes14Bit,
                        channelIndex: ch
                    )
                }
            )
            onDeviceConnected?(descriptor)
        }
    }

    /// Transmits 14-bit pitch bend feedback packet to physically reposition a motorized fader.
    public func sendMotorizedFaderFeedback(channel: Int, normalizedPosition: Float) {
        lock.lock()
        defer { lock.unlock() }

        guard isRunning, outputPort != 0 else { return }

        let clamped = max(0.0, min(1.0, normalizedPosition))
        let value14Bit = UInt16(clamped * 16383.0)
        let lsb = UInt8(value14Bit & 0x7F)
        let msb = UInt8((value14Bit >> 7) & 0x7F)

        let statusByte = UInt8(0xE0 | (max(0, min(15, channel - 1))))
        var packetData: [UInt8] = [statusByte, lsb, msb]

        var packetList = MIDIPacketList()
        var curPacket = MIDIPacketListInit(&packetList)
        curPacket = MIDIPacketListAdd(&packetList, 1024, curPacket, 0, packetData.count, &packetData)

        let destCount = MIDIGetNumberOfDestinations()
        for d in 0..<destCount {
            let dest = MIDIGetDestination(d)
            MIDISend(outputPort, dest, &packetList)
        }
    }

    // MARK: - Internal Parsing

    private func handleMIDINotification(notification: MIDINotification) {
        if notification.messageID == .msgSetupChanged {
            connectAllExistingSources()
        }
    }

    private func handleMIDIEventList(eventList: MIDIEventList) {
        // Parse incoming UMP (Universal MIDI Packet) or legacy protocol words
        var packet = eventList.packet
        for _ in 0..<eventList.numPackets {
            let word0 = packet.words.0
            let messageType = (word0 >> 28) & 0x0F

            if messageType == 0x02 { // MIDI 1.0 Channel Voice Message in UMP
                let status = UInt8((word0 >> 16) & 0xF0)
                let channel = UInt8((word0 >> 16) & 0x0F)
                let data1 = UInt8((word0 >> 8) & 0x7F)
                let data2 = UInt8(word0 & 0x7F)

                processChannelVoice(status: status, channel: channel, data1: data1, data2: data2)
            }
            packet = MIDIEventPacketNext(&packet).pointee
        }
    }

    private func processChannelVoice(status: UInt8, channel: UInt8, data1: UInt8, data2: UInt8) {
        switch status {
        case 0xB0: // Control Change (CC)
            let portId = ControlPortID("midi-ch\(channel + 1)-cc\(data1)")
            // Check for relative V-Pot (Mackie MCU relative encoding)
            if data2 & 0x40 != 0 {
                // Counter-clockwise tick
                let ticks = -Int(data2 & 0x0F)
                onSignal?(portId, .encoderTick(ticks))
            } else if data2 > 0 && data2 < 0x20 {
                // Clockwise tick
                let ticks = Int(data2)
                onSignal?(portId, .encoderTick(ticks))
            } else {
                // Standard continuous 7-bit CC [0, 127]
                let normalized = Float(data2) / 127.0
                onSignal?(portId, .continuous(normalized))
            }

        case 0xE0: // Pitch Bend (14-bit motorized fader value)
            let raw14 = (UInt16(data2) << 7) | UInt16(data1)
            let portId = ControlPortID("midi-fader-\(channel + 1)")
            onSignal?(portId, .raw14Bit(raw14))

        case 0x90: // Note On
            let portId = ControlPortID("midi-pad-\(data1)")
            let isPressed = data2 > 0
            onSignal?(portId, .digital(isPressed))

        case 0x80: // Note Off
            let portId = ControlPortID("midi-pad-\(data1)")
            onSignal?(portId, .digital(false))

        default:
            break
        }
    }
}
