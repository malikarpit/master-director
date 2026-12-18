import Foundation
import CoreGraphics

// MARK: - VideoCodec

/// Supported video codecs for recording.
public enum VideoCodec: String, Codable, Sendable, Hashable {
    case h264 = "h264"
    case hevc = "hevc"
    case proRes422 = "proRes422"
    case proRes4444 = "proRes4444"
}

// MARK: - ScreenshotFormat

/// Supported image formats for screenshots.
public enum ScreenshotFormat: String, Codable, Sendable, Hashable {
    case png = "png"
    case jpeg = "jpeg"
    case tiff = "tiff"
    case heif = "heif"
}

// MARK: - RecordingConfiguration

/// Configuration for video recording from the visual pipeline.
public struct RecordingConfiguration: Codable, Sendable, Hashable {
    /// Output file URL.
    public var outputURL: URL

    /// Video codec. Default: HEVC (hardware-accelerated).
    public var codec: VideoCodec

    /// Output resolution. Nil = match source native resolution.
    public var resolution: CGSize?

    /// Target frame rate. Default: 30.0.
    public var frameRate: Double

    /// Target bit rate in bits per second. Default: 10 Mbps.
    public var bitRate: Int

    /// Whether to include the mouse cursor in the recording.
    public var includesCursor: Bool

    /// Whether to mux audio from the AudioRouter tap alongside video.
    public var includesAudio: Bool

    /// If set, captures one frame per interval (in seconds) for timelapse.
    /// Nil = continuous recording.
    public var timelapseInterval: TimeInterval?

    /// Maximum recording duration in seconds. Nil = unlimited.
    public var maxDuration: TimeInterval?

    /// Maximum file size in bytes. Nil = unlimited.
    public var maxFileSize: UInt64?

    public init(
        outputURL: URL,
        codec: VideoCodec = .hevc,
        resolution: CGSize? = nil,
        frameRate: Double = 30.0,
        bitRate: Int = 10_000_000,
        includesCursor: Bool = true,
        includesAudio: Bool = false,
        timelapseInterval: TimeInterval? = nil,
        maxDuration: TimeInterval? = nil,
        maxFileSize: UInt64? = nil
    ) {
        self.outputURL = outputURL
        self.codec = codec
        self.resolution = resolution
        self.frameRate = frameRate
        self.bitRate = bitRate
        self.includesCursor = includesCursor
        self.includesAudio = includesAudio
        self.timelapseInterval = timelapseInterval
        self.maxDuration = maxDuration
        self.maxFileSize = maxFileSize
    }
}
