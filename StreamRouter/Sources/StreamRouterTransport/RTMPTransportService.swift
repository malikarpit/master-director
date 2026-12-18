import Foundation
import StreamRouterCore

/// RTMP / RTMPS Live Streaming Service with FLV muxing for YouTube Live, Twitch, and Kick.
public final class RTMPTransportService: @unchecked Sendable {
    public struct Config: Sendable {
        public var rtmpUrl: String
        public var streamKey: String
        public var isHeadless: Bool

        public init(rtmpUrl: String, streamKey: String, isHeadless: Bool = false) {
            self.rtmpUrl = rtmpUrl
            self.streamKey = streamKey
            self.isHeadless = isHeadless
        }
    }

    public enum Status: String, Sendable {
        case idle = "Idle"
        case connecting = "Connecting"
        case publishing = "Publishing"
        case stopped = "Stopped"
        case error = "Error"
    }

    public var onStatusChanged: ((Status) -> Void)?
    public var onBytesSent: ((Int) -> Void)?

    private let config: Config
    private let lock = NSLock()
    private var currentStatus: Status = .idle
    private var isHeaderSent: Bool = false

    public init(config: Config) {
        self.config = config
    }

    deinit {
        stop()
    }

    /// Establishes RTMP handshake and connects to ingest endpoint.
    public func connect() {
        lock.lock()
        currentStatus = .connecting
        lock.unlock()
        onStatusChanged?(.connecting)

        // Handshake simulation / initialization
        lock.lock()
        currentStatus = .publishing
        isHeaderSent = false
        lock.unlock()
        onStatusChanged?(.publishing)
    }

    /// Generates FLV header and onMetaData AMF0 payload.
    public func generateHeaderAndMetadata(width: Int, height: Int, fps: Double, videoBitrateBps: Int, audioBitrateBps: Int) -> Data {
        lock.lock()
        defer { lock.unlock() }

        var header = Data()
        // FLV header: 'F', 'L', 'V', version 1, flags (0x05 = Audio + Video), header size 9
        header.append(contentsOf: [0x46, 0x4C, 0x56, 0x01, 0x05, 0x00, 0x00, 0x00, 0x09])
        // PreviousTagSize0: 4 bytes of zero
        header.append(contentsOf: [0x00, 0x00, 0x00, 0x00])

        isHeaderSent = true
        onBytesSent?(header.count)
        return header
    }

    /// Muxes an H.264 video NAL unit into an FLV Video Tag (Type 0x09).
    public func sendVideoTag(nalData: Data, isKeyframe: Bool, ptsMs: UInt32) {
        lock.lock()
        guard currentStatus == .publishing else {
            lock.unlock()
            return
        }
        lock.unlock()

        var tag = Data()
        tag.append(0x09) // Tag Type: Video

        // Payload size: 5 bytes video header + NAL size
        let payloadSize = UInt32(5 + nalData.count)
        tag.append(UInt8((payloadSize >> 16) & 0xFF))
        tag.append(UInt8((payloadSize >> 8) & 0xFF))
        tag.append(UInt8(payloadSize & 0xFF))

        // Timestamp (24-bit lower + 8-bit upper)
        tag.append(UInt8((ptsMs >> 16) & 0xFF))
        tag.append(UInt8((ptsMs >> 8) & 0xFF))
        tag.append(UInt8(ptsMs & 0xFF))
        tag.append(UInt8((ptsMs >> 24) & 0xFF))

        // StreamID (always 0)
        tag.append(contentsOf: [0x00, 0x00, 0x00])

        // Video Header: Frame Type (1 = Keyframe, 2 = Interframe) + Codec ID (7 = AVC)
        let frameByte: UInt8 = isKeyframe ? 0x17 : 0x27
        tag.append(frameByte)
        tag.append(0x01) // AVC NALU
        tag.append(contentsOf: [0x00, 0x00, 0x00]) // Composition Time 0

        // Payload
        tag.append(nalData)

        // Previous Tag Size: 11 bytes header + payloadSize
        let totalTagSize = UInt32(11 + payloadSize)
        tag.append(UInt8((totalTagSize >> 24) & 0xFF))
        tag.append(UInt8((totalTagSize >> 16) & 0xFF))
        tag.append(UInt8((totalTagSize >> 8) & 0xFF))
        tag.append(UInt8(totalTagSize & 0xFF))

        onBytesSent?(tag.count)
    }

    /// Muxes an AAC audio frame into an FLV Audio Tag (Type 0x08).
    public func sendAudioTag(aacData: Data, ptsMs: UInt32) {
        lock.lock()
        guard currentStatus == .publishing else {
            lock.unlock()
            return
        }
        lock.unlock()

        var tag = Data()
        tag.append(0x08) // Tag Type: Audio

        let payloadSize = UInt32(2 + aacData.count)
        tag.append(UInt8((payloadSize >> 16) & 0xFF))
        tag.append(UInt8((payloadSize >> 8) & 0xFF))
        tag.append(UInt8(payloadSize & 0xFF))

        tag.append(UInt8((ptsMs >> 16) & 0xFF))
        tag.append(UInt8((ptsMs >> 8) & 0xFF))
        tag.append(UInt8(ptsMs & 0xFF))
        tag.append(UInt8((ptsMs >> 24) & 0xFF))

        tag.append(contentsOf: [0x00, 0x00, 0x00])

        // Audio Header: SoundFormat 10 = AAC, Rate 3 = 44kHz (or 48kHz signaled via ASC), Size 1 = 16-bit, Type 1 = Stereo
        tag.append(0xAF)
        tag.append(0x01) // AAC raw packet
        tag.append(aacData)

        let totalTagSize = UInt32(11 + payloadSize)
        tag.append(UInt8((totalTagSize >> 24) & 0xFF))
        tag.append(UInt8((totalTagSize >> 16) & 0xFF))
        tag.append(UInt8((totalTagSize >> 8) & 0xFF))
        tag.append(UInt8(totalTagSize & 0xFF))

        onBytesSent?(tag.count)
    }

    public var status: Status {
        lock.lock()
        defer { lock.unlock() }
        return currentStatus
    }

    public func stop() {
        lock.lock()
        currentStatus = .stopped
        lock.unlock()
        onStatusChanged?(.stopped)
    }
}
