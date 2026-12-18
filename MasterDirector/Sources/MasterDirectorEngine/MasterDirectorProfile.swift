import Foundation
import AudioRouterCore
import VisualRouterCore
import ControlRouterCore
import StreamRouterCore

/// Pre-configured, carrier-grade master studio broadcast profiles.
public struct MasterDirectorProfile: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let description: String
    public let videoDescriptor: VideoStreamDescriptor
    public let audioDescriptor: AudioStreamDescriptor
    public let transports: [NetworkTransportType]
    public let isTallyFeedbackEnabled: Bool

    public init(
        id: String,
        name: String,
        description: String,
        videoDescriptor: VideoStreamDescriptor,
        audioDescriptor: AudioStreamDescriptor,
        transports: [NetworkTransportType],
        isTallyFeedbackEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.videoDescriptor = videoDescriptor
        self.audioDescriptor = audioDescriptor
        self.transports = transports
        self.isTallyFeedbackEnabled = isTallyFeedbackEnabled
    }

    /// Cinema 4K Broadcast Master: 4K60 HEVC HDR10, 16-channel AES67 uncompressed audio, NDI 6 LAN & SRT WAN.
    public static var cinema4KMaster: MasterDirectorProfile {
        MasterDirectorProfile(
            id: "cinema-4k-master",
            name: "Cinema 4K Broadcast Master",
            description: "4K60p HEVC Main10 HDR with 16-ch uncompressed studio audio to NDI and SRT",
            videoDescriptor: VideoStreamDescriptor(width: 3840, height: 2160, fps: 60.0, codec: .hevc, bitrateBps: 25_000_000, isHDR: true),
            audioDescriptor: AudioStreamDescriptor(sampleRate: 48000, channelCount: 16, codec: .pcm24, bitrateBps: 18_432_000),
            transports: [
                .ndi(channelName: "Mac Studio 4K Program"),
                .srt(destinationHost: "127.0.0.1", port: 9000, latencyMs: 80, passphrase: nil),
                .aes67Rtp(multicastIp: "239.69.1.1", port: 5004)
            ]
        )
    }

    /// Live Podcast & Streaming: 1080p60 H.264, ITU-R BS.775 stereo AAC to YouTube/Twitch and WebRTC remote callers.
    public static var livePodcastStream: MasterDirectorProfile {
        MasterDirectorProfile(
            id: "live-podcast-stream",
            name: "Live Podcast & Multi-Destination Stream",
            description: "1080p60 H.264 with ITU-R BS.775 stereo downmix to YouTube/Twitch and WebRTC",
            videoDescriptor: VideoStreamDescriptor(width: 1920, height: 1080, fps: 60.0, codec: .h264, bitrateBps: 6_000_000),
            audioDescriptor: AudioStreamDescriptor(sampleRate: 48000, channelCount: 2, codec: .aacLC, bitrateBps: 320_000),
            transports: [
                .rtmp(streamUrl: "rtmp://live.youtube.com/app", streamKey: "live_stream_key"),
                .webrtc(whipEndpoint: "https://broadcast.live/whip", authToken: nil),
                .ndi(channelName: "Podcast Program")
            ]
        )
    }

    /// Ultra-Low Latency Intercom & Wireless Monitoring (<100ms).
    public static var ultraLowLatencyIntercom: MasterDirectorProfile {
        MasterDirectorProfile(
            id: "low-latency-intercom",
            name: "Ultra-Low Latency Wireless Intercom",
            description: "Sub-100ms bidirectional audio and video monitoring for iPads and field producers",
            videoDescriptor: VideoStreamDescriptor(width: 1280, height: 720, fps: 30.0, codec: .h264, bitrateBps: 2_500_000),
            audioDescriptor: AudioStreamDescriptor(sampleRate: 48000, channelCount: 2, codec: .opus, bitrateBps: 128_000),
            transports: [
                .webrtc(whipEndpoint: "https://broadcast.live/intercom", authToken: nil)
            ]
        )
    }
}
