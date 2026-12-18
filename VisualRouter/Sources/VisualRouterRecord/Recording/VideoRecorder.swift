import Foundation
import AVFoundation
import VideoToolbox
import CoreVideo
import CoreMedia
import OSLog
import VisualRouterCore
import VisualRouterPipeline

private let logger = Logger(subsystem: "com.visualrouter.record", category: "VideoRecorder")

// MARK: - VideoRecorder

/// Records processed visual frames to disk using AVAssetWriter with hardware-accelerated encoding.
///
/// Implements the `VisualTapReceiver` protocol to receive frames directly from the pipeline's
/// downstream tap, enabling recording of the processed (not raw) visual data.
public final class VideoRecorder: @unchecked Sendable, VisualTapReceiver {

    // MARK: - State

    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var startTime: CMTime?
    private var lastFrameTime: CMTime = .zero
    private var frameCount: UInt64 = 0
    private var isRecordingActive: Bool = false
    private let lock = NSLock()
    private let writerQueue = DispatchQueue(label: "com.visualrouter.record.writer", qos: .userInitiated)

    /// The active recording configuration, if recording.
    public private(set) var configuration: RecordingConfiguration?

    /// Whether recording is currently active.
    public var isRecording: Bool {
        lock.withLock { isRecordingActive }
    }

    /// Total frames written in the current recording.
    public var totalFramesWritten: UInt64 {
        lock.withLock { frameCount }
    }

    /// Duration of the current recording in seconds.
    public var currentDuration: TimeInterval {
        lock.withLock {
            guard let start = startTime else { return 0 }
            let elapsed = CMTimeSubtract(lastFrameTime, start)
            return CMTimeGetSeconds(elapsed)
        }
    }

    public init() {}

    // MARK: - Recording Control

    /// Starts recording to the specified output URL.
    public func startRecording(config: RecordingConfiguration, width: Int, height: Int) throws {
        lock.withLock {
            guard !isRecordingActive else { return }
        }

        // Ensure output directory exists
        let directory = config.outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // Remove existing file
        try? FileManager.default.removeItem(at: config.outputURL)

        // Create AVAssetWriter
        let writer = try AVAssetWriter(outputURL: config.outputURL, fileType: .mov)

        // Video output settings
        let codecType: AVVideoCodecType
        switch config.codec {
        case .h264: codecType = .h264
        case .hevc: codecType = .hevc
        case .proRes422: codecType = .proRes422
        case .proRes4444: codecType = .proRes4444
        }

        let outputWidth = config.resolution?.width ?? CGFloat(width)
        let outputHeight = config.resolution?.height ?? CGFloat(height)

        var videoSettings: [String: Any] = [
            AVVideoCodecKey: codecType,
            AVVideoWidthKey: Int(outputWidth),
            AVVideoHeightKey: Int(outputHeight),
        ]

        // Add compression settings for H.264/HEVC
        if config.codec == .h264 || config.codec == .hevc {
            videoSettings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: config.bitRate,
                AVVideoExpectedSourceFrameRateKey: config.frameRate,
                AVVideoMaxKeyFrameIntervalKey: config.frameRate * 2,
                AVVideoProfileLevelKey: config.codec == .hevc
                    ? (kVTProfileLevel_HEVC_Main_AutoLevel as String)
                    : AVVideoProfileLevelH264HighAutoLevel,
            ]
        }

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true

        // Pixel buffer adaptor for direct CVPixelBuffer append
        let sourcePixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(outputWidth),
            kCVPixelBufferHeightKey as String: Int(outputHeight),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: sourcePixelBufferAttributes
        )

        guard writer.canAdd(videoInput) else {
            throw VisualCaptureError.recordingFailed("Cannot add video input to writer")
        }
        writer.add(videoInput)

        guard writer.startWriting() else {
            throw VisualCaptureError.recordingFailed("Failed to start writing: \(writer.error?.localizedDescription ?? "unknown")")
        }

        lock.withLock {
            self.assetWriter = writer
            self.videoInput = videoInput
            self.pixelBufferAdaptor = adaptor
            self.startTime = nil
            self.lastFrameTime = .zero
            self.frameCount = 0
            self.configuration = config
            self.isRecordingActive = true
        }

        logger.info("Started recording to \(config.outputURL.lastPathComponent) (\(codecType.rawValue), \(Int(outputWidth))×\(Int(outputHeight)), \(Int(config.frameRate))fps)")
    }

    /// Stops the current recording and finalizes the file.
    public func stopRecording() async -> URL? {
        let (writer, input, url): (AVAssetWriter?, AVAssetWriterInput?, URL?) = lock.withLock {
            let w = assetWriter
            let i = videoInput
            let u = configuration?.outputURL
            isRecordingActive = false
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
            self.assetWriter = nil
            self.videoInput = nil
            self.pixelBufferAdaptor = nil
            self.configuration = nil
        }

        if let url {
            let duration = currentDuration
            logger.info("Recording finished: \(url.lastPathComponent), \(self.frameCount) frames, \(String(format: "%.1f", duration))s")
        }

        return url
    }

    // MARK: - VisualTapReceiver

    public func pushFrame(_ pixelBuffer: CVPixelBuffer, presentationTime: CMTime, sequenceNumber: UInt64) {
        guard lock.withLock({ isRecordingActive }) else { return }

        writerQueue.async { [weak self] in
            self?.writeFrame(pixelBuffer, presentationTime: presentationTime, sequenceNumber: sequenceNumber)
        }
    }

    // MARK: - Frame Writing

    private func writeFrame(_ pixelBuffer: CVPixelBuffer, presentationTime: CMTime, sequenceNumber: UInt64) {
        let (writer, input, adaptor, recording): (AVAssetWriter?, AVAssetWriterInput?, AVAssetWriterInputPixelBufferAdaptor?, Bool) = lock.withLock {
            (assetWriter, videoInput, pixelBufferAdaptor, isRecordingActive)
        }

        guard recording, let writer, let input, let adaptor else { return }

        // Set start time on first frame
        if lock.withLock({ startTime }) == nil {
            writer.startSession(atSourceTime: presentationTime)
            lock.withLock { startTime = presentationTime }
        }

        // Check max duration
        if let maxDuration = lock.withLock({ configuration?.maxDuration }) {
            let elapsed = CMTimeGetSeconds(CMTimeSubtract(presentationTime, lock.withLock({ startTime! })))
            if elapsed >= maxDuration {
                logger.info("Max recording duration reached (\(maxDuration)s)")
                lock.withLock { isRecordingActive = false }
                return
            }
        }

        // Append frame
        guard input.isReadyForMoreMediaData else {
            logger.debug("Writer not ready, dropping frame \(sequenceNumber)")
            return
        }

        let success = adaptor.append(pixelBuffer, withPresentationTime: presentationTime)
        if success {
            lock.withLock {
                frameCount += 1
                lastFrameTime = presentationTime
            }
        } else {
            logger.error("Failed to append frame \(sequenceNumber): \(writer.error?.localizedDescription ?? "unknown")")
        }
    }
}
