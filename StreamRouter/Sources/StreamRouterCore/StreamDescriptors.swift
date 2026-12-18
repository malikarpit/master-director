import Foundation

/// Video compression format handled by hardware encoders.
public enum VideoCodec: String, Sendable, Codable {
    case h264
    case hevc
    case prores422
    case prores4444
    case ndiSpeedHQ
}

/// Audio compression and transmission format.
public enum AudioCodec: String, Sendable, Codable {
    case pcm24
    case aacLC
    case aacHE
    case opus
}

/// Detailed specification for a video stream track.
public struct VideoStreamDescriptor: Sendable, Equatable, Hashable {
    public var width: Int
    public var height: Int
    public var fps: Double
    public var codec: VideoCodec
    public var bitrateBps: Int
    public var keyframeInterval: Int
    public var isHDR: Bool

    public init(
        width: Int = 1920,
        height: Int = 1080,
        fps: Double = 60.0,
        codec: VideoCodec = .h264,
        bitrateBps: Int = 6_000_000,
        keyframeInterval: Int = 60,
        isHDR: Bool = false
    ) {
        self.width = width
        self.height = height
        self.fps = fps
        self.codec = codec
        self.bitrateBps = bitrateBps
        self.keyframeInterval = keyframeInterval
        self.isHDR = isHDR
    }

    public static var hd1080p60: VideoStreamDescriptor {
        VideoStreamDescriptor(width: 1920, height: 1080, fps: 60.0, codec: .h264, bitrateBps: 6_000_000)
    }

    public static var uhd4k60HDR: VideoStreamDescriptor {
        VideoStreamDescriptor(width: 3840, height: 2160, fps: 60.0, codec: .hevc, bitrateBps: 25_000_000, isHDR: true)
    }
}

/// Detailed specification for an audio stream track.
public struct AudioStreamDescriptor: Sendable, Equatable, Hashable {
    public var sampleRate: Double
    public var channelCount: Int
    public var codec: AudioCodec
    public var bitrateBps: Int

    public var channels: Int { channelCount }

    public init(
        sampleRate: Double = 48000.0,
        channelCount: Int = 2,
        codec: AudioCodec = .aacLC,
        bitrateBps: Int = 256_000
    ) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.codec = codec
        self.bitrateBps = bitrateBps
    }

    public static var studioStereo: AudioStreamDescriptor {
        AudioStreamDescriptor(sampleRate: 48000.0, channelCount: 2, codec: .aacLC, bitrateBps: 320_000)
    }

    public static var broadcastSurround51: AudioStreamDescriptor {
        AudioStreamDescriptor(sampleRate: 48000.0, channelCount: 6, codec: .pcm24, bitrateBps: 6_912_000)
    }
}

/// Complete broadcast streaming session configuration manifest.
public struct StreamManifest: Identifiable, Sendable, Equatable {
    public let id: StreamSessionID
    public var name: String
    public var video: VideoStreamDescriptor
    public var audio: AudioStreamDescriptor
    public var transports: [NetworkTransportType]

    public init(
        id: StreamSessionID = StreamSessionID(),
        name: String = "Master Broadcast Stream",
        video: VideoStreamDescriptor = .hd1080p60,
        audio: AudioStreamDescriptor = .studioStereo,
        transports: [NetworkTransportType] = []
    ) {
        self.id = id
        self.name = name
        self.video = video
        self.audio = audio
        self.transports = transports
    }
}

