import Foundation
import CoreMIDI
import ControlRouterCore

/// Publishes virtual CoreMIDI destination and source endpoints for integration with external DAWs.
public final class VirtualDevicePublisher: @unchecked Sendable {
    private var client = MIDIClientRef()
    private var virtualSource = MIDIEndpointRef()
    private let lock = NSLock()
    private var isPublished: Bool = false

    public init() {}

    deinit {
        unpublish()
    }

    /// Publishes the virtual MIDI interface to macOS.
    public func publish(name: String = "ControlRouter Virtual Out") {
        lock.lock()
        defer { lock.unlock() }

        guard !isPublished else { return }

        let clientName = "\(name) Client" as CFString
        var status = MIDIClientCreateWithBlock(clientName, &client, nil)
        guard status == noErr else { return }

        let endpointName = name as CFString
        status = MIDISourceCreate(client, endpointName, &virtualSource)
        if status == noErr {
            isPublished = true
        }
    }

    /// Unpublishes and disposes virtual MIDI endpoints.
    public func unpublish() {
        lock.lock()
        defer { lock.unlock() }

        guard isPublished else { return }
        if virtualSource != 0 { MIDIEndpointDispose(virtualSource) }
        if client != 0 { MIDIClientDispose(client) }
        virtualSource = 0
        client = 0
        isPublished = false
    }

    /// Dispatches a virtual MIDI CC message to all listening DAWs.
    public func sendControlChange(channel: UInt8, ccNumber: UInt8, value: UInt8) {
        lock.lock()
        defer { lock.unlock() }

        guard isPublished, virtualSource != 0 else { return }

        var packetData: [UInt8] = [
            UInt8(0xB0 | (channel & 0x0F)),
            ccNumber & 0x7F,
            value & 0x7F
        ]

        var packetList = MIDIPacketList()
        var curPacket = MIDIPacketListInit(&packetList)
        curPacket = MIDIPacketListAdd(&packetList, 1024, curPacket, 0, packetData.count, &packetData)

        MIDIReceived(virtualSource, &packetList)
    }
}
