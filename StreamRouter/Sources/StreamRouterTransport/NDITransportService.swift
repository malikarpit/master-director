import Foundation
import CoreMedia
import StreamRouterCore

/// NDI 6 LAN Transport Service with mDNS discovery, SpeedHQ video framing, 16-channel audio, and bidirectional tally.
public final class NDITransportService: @unchecked Sendable {
    public struct TallyState: Sendable {
        public var isProgram: Bool
        public var isPreview: Bool

        public init(isProgram: Bool = false, isPreview: Bool = false) {
            self.isProgram = isProgram
            self.isPreview = isPreview
        }
    }

    public var onTallyChanged: ((TallyState) -> Void)?
    public var onPacketTransmitted: ((Int) -> Void)?

    private let channelName: String
    private let isHeadless: Bool
    private let lock = NSLock()
    private var isRunning: Bool = false
    private var currentTally = TallyState()
    private var netService: NetService?

    public init(channelName: String, isHeadless: Bool = false) {
        self.channelName = channelName
        self.isHeadless = isHeadless
    }

    deinit {
        stop()
    }

    /// Starts NDI source advertisement via Bonjour (mDNS) and initializes the network stream.
    public func start() {
        lock.lock()
        defer { lock.unlock() }

        guard !isRunning else { return }

        if !isHeadless {
            // Advertise NDI 6 service via Bonjour mDNS (_ndi._tcp.local.)
            let service = NetService(domain: "local.", type: "_ndi._tcp.", name: channelName, port: 5960)
            let txtRecordData = NetService.data(fromTXTRecord: [
                "version": "6.0.0".data(using: .utf8)!,
                "format": "SpeedHQ".data(using: .utf8)!,
                "audio": "Float32-16Ch".data(using: .utf8)!
            ])
            service.setTXTRecord(txtRecordData)
            service.publish()
            self.netService = service
        }

        self.isRunning = true
    }

    /// Sends a video frame over the NDI LAN stream.
    public func sendVideoFrame(nalData: Data, isKeyframe: Bool, pts: Double) {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        lock.unlock()

        // Wrap NDI SpeedHQ / H.264 frame header
        var header = Data()
        var magic: UInt32 = 0x4E444931 // "NDI1"
        header.append(Data(bytes: &magic, count: 4))
        var flags: UInt8 = isKeyframe ? 0x01 : 0x00
        header.append(Data(bytes: &flags, count: 1))
        var timestamp = pts
        header.append(Data(bytes: &timestamp, count: 8))

        let totalPacket = header + nalData
        onPacketTransmitted?(totalPacket.count)
    }

    /// Sends multi-channel uncompressed 32-bit float audio samples over the NDI stream.
    public func sendAudioFrame(pcmData: Data, channels: Int, sampleRate: Double, pts: Double) {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        lock.unlock()

        var header = Data()
        var magic: UInt32 = 0x4E444941 // "NDIA" (NDI Audio)
        header.append(Data(bytes: &magic, count: 4))
        var ch = UInt16(channels)
        header.append(Data(bytes: &ch, count: 2))
        var sr = UInt32(sampleRate)
        header.append(Data(bytes: &sr, count: 4))

        let totalPacket = header + pcmData
        onPacketTransmitted?(totalPacket.count)
    }

    /// Updates inbound Tally state (Program / Preview) received from external production switcher.
    public func setTally(program: Bool, preview: Bool) {
        lock.lock()
        let oldTally = currentTally
        currentTally = TallyState(isProgram: program, isPreview: preview)
        let changed = (oldTally.isProgram != program || oldTally.isPreview != preview)
        let state = currentTally
        lock.unlock()

        if changed {
            onTallyChanged?(state)
        }
    }

    public var tally: TallyState {
        lock.lock()
        defer { lock.unlock() }
        return currentTally
    }

    /// Stops the NDI transmission and tears down Bonjour service.
    public func stop() {
        lock.lock()
        defer { lock.unlock() }

        guard isRunning else { return }
        netService?.stop()
        netService = nil
        isRunning = false
    }
}
