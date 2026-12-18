import Foundation

/// Active network transmission protocols supported by StreamRouter.
public enum NetworkTransportType: Sendable, Equatable, Hashable {
    /// NDI 6 / NDI HX Local Network Broadcast
    case ndi(channelName: String)

    /// SRT (Secure Reliable Transport) Point-to-Point WAN streaming
    case srt(destinationHost: String, port: UInt16, latencyMs: Int, passphrase: String?)

    /// WebRTC WHIP / WHEP ultra-low latency browser streaming
    case webrtc(whipEndpoint: String, authToken: String?)

    /// RTMP / RTMPS live streaming to Twitch, YouTube, or Kick
    case rtmp(streamUrl: String, streamKey: String)

    /// AES67 / SMPTE ST 2110-30 multicast RTP studio audio streaming
    case aes67Rtp(multicastIp: String, port: UInt16)

    public var protocolName: String {
        switch self {
        case .ndi: return "NDI 6"
        case .srt: return "SRT"
        case .webrtc: return "WebRTC"
        case .rtmp: return "RTMP"
        case .aes67Rtp: return "AES67"
        }
    }
}
