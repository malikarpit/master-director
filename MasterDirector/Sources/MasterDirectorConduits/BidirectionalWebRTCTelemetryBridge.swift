import Foundation
import StreamRouterCore
import StreamRouterTransport
import ControlRouterCore

/// Bidirectional WebRTC SCTP DataChannel bridge allowing remote browsers (iPhones/iPads)
/// to control host audio faders and receive 60Hz binary VU telemetry and tally indicators.
public final class BidirectionalWebRTCTelemetryBridge: @unchecked Sendable {
    public struct RemoteControlPacket: Sendable {
        public let channelIndex: Int
        public let normalizedValue: Float
    }

    public var onRemoteFaderReceived: ((RemoteControlPacket) -> Void)?
    public var onTelemetryBroadcast: ((Data) -> Void)?

    private let webrtcTransport: WebRTCTransportService
    private let modulationMatrix: ControlModulationMatrix
    private let lock = NSLock()
    private var sequenceNumber: UInt32 = 0
    private var isRunning: Bool = false

    public init(webrtcTransport: WebRTCTransportService, modulationMatrix: ControlModulationMatrix) {
        self.webrtcTransport = webrtcTransport
        self.modulationMatrix = modulationMatrix
        setupHandlers()
    }

    private func setupHandlers() {
        // Wire incoming messages from remote browser DataChannel
        webrtcTransport.onDataChannelMessage = { [weak self] messageData in
            self?.handleIncomingMessage(messageData)
        }
    }

    public func start() {
        lock.lock()
        defer { lock.unlock() }
        isRunning = true
    }

    /// Handles binary or text packet received from remote browser touch surface.
    public func handleIncomingMessage(_ data: Data) {
        // Format: [ChannelIndex: UInt8, Value: Float32 (BigEndian)]
        if data.count >= 5 {
            let channelIndex = Int(data[0])
            var rawFloat: UInt32 = 0
            _ = withUnsafeMutableBytes(of: &rawFloat) { ptr in
                data.copyBytes(to: ptr, from: 1..<5)
            }
            let value = Float(bitPattern: UInt32(bigEndian: rawFloat))
            let packet = RemoteControlPacket(channelIndex: channelIndex, normalizedValue: value)

            modulationMatrix.modulateAudioChannel(channelIndex: channelIndex, normalizedValue: value)
            onRemoteFaderReceived?(packet)
        } else if let text = String(data: data, encoding: .utf8) {
            // Text fallback: "ch=1&val=0.75"
            let pairs = text.components(separatedBy: "&")
            var ch = 0
            var val: Float = 0.0
            for p in pairs {
                let kv = p.components(separatedBy: "=")
                if kv.count == 2 {
                    if kv[0] == "ch" { ch = Int(kv[1]) ?? 0 }
                    if kv[0] == "val" { val = Float(kv[1]) ?? 0.0 }
                }
            }
            let packet = RemoteControlPacket(channelIndex: ch, normalizedValue: val)
            modulationMatrix.modulateAudioChannel(channelIndex: ch, normalizedValue: val)
            onRemoteFaderReceived?(packet)
        }
    }

    /// Packs and broadcasts a 60Hz binary telemetry packet to all connected remote mobile browsers:
    /// [Magic (4B: "TELM"), Sequence (4B), VU_L (4B), VU_R (4B), TallyFlags (1B)] = 17 bytes
    public func broadcastHostTelemetry(vuLeft: Float, vuRight: Float, isProgram: Bool, isPreview: Bool) {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        let seq = sequenceNumber
        sequenceNumber &+= 1
        lock.unlock()

        var packet = Data()
        var magic: UInt32 = UInt32(0x54454C4D).bigEndian // "TELM"
        packet.append(Data(bytes: &magic, count: 4))

        var seqBig = seq.bigEndian
        packet.append(Data(bytes: &seqBig, count: 4))

        var vuLBig = vuLeft.bitPattern.bigEndian
        packet.append(Data(bytes: &vuLBig, count: 4))

        var vuRBig = vuRight.bitPattern.bigEndian
        packet.append(Data(bytes: &vuRBig, count: 4))

        var flags: UInt8 = 0
        if isProgram { flags |= 0x01 }
        if isPreview { flags |= 0x02 }
        packet.append(flags)

        webrtcTransport.sendDataChannelMessage(packet)
        onTelemetryBroadcast?(packet)
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        isRunning = false
    }
}
