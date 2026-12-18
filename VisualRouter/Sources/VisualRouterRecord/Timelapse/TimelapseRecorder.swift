import Foundation
import AVFoundation
import CoreVideo
import CoreMedia
import OSLog
import VisualRouterCore
import VisualRouterPipeline

private let logger = Logger(subsystem: "com.visualrouter.record", category: "Timelapse")

// MARK: - TimelapseRecorder

/// Interval-based frame capture for timelapse video creation.
///
/// Captures one frame every N seconds and assembles them into a video
/// at a configurable playback frame rate.
public final class TimelapseRecorder: @unchecked Sendable, VisualTapReceiver {

    // MARK: - State

    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var capturedFrames: UInt64 = 0
    private var lastCaptureTime: CFAbsoluteTime = 0
    private var isActive: Bool = false
    private var captureInterval: TimeInterval = 1.0
    private var playbackFrameRate: Double = 30.0
    private let lock = NSLock()
    private let writerQueue = DispatchQueue(label: "com.visualrouter.timelapse.writer", qos: .utility)

    public private(set) var outputURL: URL?

    /// Whether the timelapse recorder is active.
    public var isRecording: Bool {
        lock.withLock { isActive }
    }

    /// Number of frames captured so far.
    public var framesCaptured: UInt64 {
        lock.withLock { capturedFrames }
    }

    public init() {}

    // MARK: - Control

    /// Starts timelapse recording.
    ///
    /// - Parameters:
    ///   - outputURL: Destination file URL for the timelapse video.
    ///   - width: Frame width in pixels.
    ///   - height: Frame height in pixels.
    ///   - captureInterval: Seconds between captured frames. Default: 1.0.
    ///   - playbackFrameRate: Playback frame rate of the output video. Default: 30.
    ///   - codec: Video codec. Default: HEVC.
    public func startRecording(
        outputURL: URL,
        width: Int,
        height: Int,
        captureInterval: TimeInterval = 1.0,
        playbackFrameRate: Double = 30.0,
        codec: VideoCodec = .hevc
    ) throws {
        lock.withLock {
            guard !isActive else { return }
        }

        // Ensure output directory exists
        let directory = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: outputURL)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)

        let codecType: AVVideoCodecType
        switch codec {
        case .h264: codecType = .h264
        case .hevc: codecType = .hevc
        case .proRes422: codecType = .proRes422
        case .proRes4444: codecType = .proRes4444
        }

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: codecType,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false // Timelapse is not real-time

        let sourceAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: sourceAttrs
        )

        guard writer.canAdd(input) else {
            throw VisualCaptureError.recordingFailed("Cannot add video input for timelapse")
        }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        lock.withLock {
            self.assetWriter = writer
            self.videoInput = input
            self.pixelBufferAdaptor = adaptor
            self.capturedFrames = 0
            self.lastCaptureTime = 0
            self.captureInterval = captureInterval
            self.playbackFrameRate = playbackFrameRate
            self.outputURL = outputURL
            self.isActive = true
        }

        logger.info("Timelapse started: interval=\(captureInterval)s, playback=\(playbackFrameRate)fps, \(width)×\(height)")
    }

    /// Stops the timelapse recording and finalizes the file.
    public func stopRecording() async -> URL? {
        let (writer, input, url): (AVAssetWriter?, AVAssetWriterInput?, URL?) = lock.withLock {
            let w = assetWriter
            let i = videoInput
            let u = outputURL
            isActive = false
            return (w, i, u)
        }

        guard let writer, let input else { return nil }

        input.markAsFinished()

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting {
                continuation.resume()
            }
        }

        lock.withLock {
            assetWriter = nil
            videoInput = nil
            pixelBufferAdaptor = nil
        }

        let frames = lock.withLock { capturedFrames }
        logger.info("Timelapse finished: \(frames) frames captured → \(url?.lastPathComponent ?? "nil")")
        return url
    }

    // MARK: - VisualTapReceiver

    public func pushFrame(_ pixelBuffer: CVPixelBuffer, presentationTime: CMTime, sequenceNumber: UInt64) {
        guard lock.withLock({ isActive }) else { return }

        let now = CFAbsoluteTimeGetCurrent()
        let interval: TimeInterval = lock.withLock { captureInterval }

        // Only capture at the specified interval
        if now - lock.withLock({ lastCaptureTime }) < interval { return }

        lock.withLock { lastCaptureTime = now }

        writerQueue.async { [weak self] in
            self?.appendTimelapseFrame(pixelBuffer)
        }
    }

    // MARK: - Frame Append

    private func appendTimelapseFrame(_ pixelBuffer: CVPixelBuffer) {
        let (input, adaptor, frameNum, fps): (AVAssetWriterInput?, AVAssetWriterInputPixelBufferAdaptor?, UInt64, Double) = lock.withLock {
            (videoInput, pixelBufferAdaptor, capturedFrames, playbackFrameRate)
        }

        guard let input, let adaptor, input.isReadyForMoreMediaData else { return }

        // Calculate presentation time based on playback frame rate
        let time = CMTime(value: CMTimeValue(frameNum), timescale: CMTimeScale(fps))

        let success = adaptor.append(pixelBuffer, withPresentationTime: time)
        if success {
            lock.withLock { capturedFrames += 1 }
        } else {
            logger.error("Failed to append timelapse frame \(frameNum)")
        }
    }
}
