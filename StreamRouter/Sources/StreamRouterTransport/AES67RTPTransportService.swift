import Foundation
import StreamRouterCore

/// AES67 & SMPTE ST 2110-30 Broadcast Studio Audio over Multicast RTP.
public final class AES67RTPTransportService: @unchecked Sendable {
    public struct Config: Sendable {
        public var multicastAddress: String
        public var port: UInt16
        public var channelCount: Int
        public var sampleRate: Double
        public var packetTimeMs: Double // typically 1.0 ms (48 samples @ 48 kHz)
        public var ssrc: UInt32
        public var isHeadless: Bool

        public init(
            multicastAddress: String = "239.69.1.1",
            port: UInt16 = 5004,
            channelCount: Int = 8,
            sampleRate: Double = 48_000,
            packetTimeMs: Double = 1.0,
            ssrc: UInt32 = 0x12345678,
            isHeadless: Bool = false
        ) {
            self.multicastAddress = multicastAddress
            self.port = port
            self.channelCount = channelCount
            self.sampleRate = sampleRate
            self.packetTimeMs = packetTimeMs
            self.ssrc = ssrc
            self.isHeadless = isHeadless
        }
    }

    public var onPacketTransmitted: ((Data) -> Void)?

    private let config: Config
    private let lock = NSLock()
    private var sequenceNumber: UInt16 = 0
    private var timestamp: UInt32 = 0
    private var isStreaming: Bool = false

    public init(config: Config) {
        self.config = config
    }

    deinit {
        stop()
    }

    public func start() {
        lock.lock()
        defer { lock.unlock() }
        isStreaming = true
    }

    /// Generates standard SDP description for SAP / Ravenna announcement.
    public func generateSDP() -> String {
        return """
        v=0
        o=- \(config.ssrc) 1 IN IP4 \(config.multicastAddress)
        s=StreamRouter AES67 Stream
        c=IN IP4 \(config.multicastAddress)/32
        t=0 0
        m=audio \(config.port) RTP/AVP 98
        a=rtpmap:98 L24/\(Int(config.sampleRate))/\(config.channelCount)
        a=ptime:\(config.packetTimeMs)
        a=ts-refclk:ptp=IEEE1588-2008:00-1B-21-FF-FE-00-00-00:0
        """
    }

    /// Packages uncompressed 24-bit PCM audio samples into an RFC 3550 RTP multicast packet.
    public func sendAudioPacket(pcm24Samples: Data) {
        lock.lock()
        guard isStreaming else {
            lock.unlock()
            return
        }

        let currentSeq = sequenceNumber
        sequenceNumber &+= 1

        let samplesPerPacket = UInt32(config.sampleRate * (config.packetTimeMs / 1000.0))
        let currentTs = timestamp
        timestamp &+= samplesPerPacket
        lock.unlock()

        // 12-byte RFC 3550 RTP Header:
        // Byte 0: V=2, P=0, X=0, CC=0 -> 0x80
        // Byte 1: M=0, PT=98 -> 0x62
        var rtpHeader = Data([0x80, 0x62])

        var seqBig = currentSeq.bigEndian
        rtpHeader.append(Data(bytes: &seqBig, count: 2))

        var tsBig = currentTs.bigEndian
        rtpHeader.append(Data(bytes: &tsBig, count: 4))

        var ssrcBig = config.ssrc.bigEndian
        rtpHeader.append(Data(bytes: &ssrcBig, count: 4))

        let rtpPacket = rtpHeader + pcm24Samples
        onPacketTransmitted?(rtpPacket)
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        isStreaming = false
    }
}
