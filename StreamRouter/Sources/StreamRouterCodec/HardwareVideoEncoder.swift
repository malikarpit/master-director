import Foundation
import VideoToolbox
import CoreMedia
import StreamRouterCore

/// Real-time hardware video compression session powered by Apple VideoToolbox.
public final class HardwareVideoEncoder: @unchecked Sendable {
    public var onEncodedData: ((Data, Bool, Double) -> Void)?

    private var compressionSession: VTCompressionSession?
    private let descriptor: VideoStreamDescriptor
    private let lock = NSLock()
    private var isConfigured: Bool = false
    private var forceNextKeyframe: Bool = false

    public init(descriptor: VideoStreamDescriptor) {
        self.descriptor = descriptor
    }

    deinit {
        teardown()
    }

    /// Initializes the VideoToolbox compression session with zero-copy IOSurface properties.
    public func setup() throws {
        lock.lock()
        defer { lock.unlock() }

        guard !isConfigured else { return }

        let codecType: CMVideoCodecType
        switch descriptor.codec {
        case .h264, .ndiSpeedHQ:
            codecType = kCMVideoCodecType_H264
        case .hevc:
            codecType = kCMVideoCodecType_HEVC
        case .prores422:
            codecType = kCMVideoCodecType_AppleProRes422
        case .prores4444:
            codecType = kCMVideoCodecType_AppleProRes4444
        }

        let encoderCallback: VTCompressionOutputCallback = { outputCallbackRefCon, _, status, flags, sampleBuffer in
            guard status == noErr, let sampleBuffer = sampleBuffer, let refCon = outputCallbackRefCon else { return }
            let this = Unmanaged<HardwareVideoEncoder>.fromOpaque(refCon).takeUnretainedValue()
            this.handleEncodedSampleBuffer(sampleBuffer, flags: flags)
        }

        let refCon = Unmanaged.passUnretained(self).toOpaque()

        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]

        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(descriptor.width),
            height: Int32(descriptor.height),
            codecType: codecType,
            encoderSpecification: nil,
            imageBufferAttributes: pixelBufferAttributes as CFDictionary,
            compressedDataAllocator: nil,
            outputCallback: encoderCallback,
            refcon: refCon,
            compressionSessionOut: &session
        )

        guard status == noErr, let activeSession = session else {
            throw NSError(domain: "StreamRouterCodec", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "VTCompressionSessionCreate failed: \(status)"])
        }

        // Configure Real-Time Hardware Encoder Properties
        VTSessionSetProperty(activeSession, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(activeSession, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: descriptor.fps))
        VTSessionSetProperty(activeSession, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: descriptor.keyframeInterval))
        VTSessionSetProperty(activeSession, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: descriptor.bitrateBps))

        if descriptor.codec == .h264 {
            VTSessionSetProperty(activeSession, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        } else if descriptor.codec == .hevc {
            if descriptor.isHDR {
                VTSessionSetProperty(activeSession, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_HEVC_Main10_AutoLevel)
            } else {
                VTSessionSetProperty(activeSession, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_HEVC_Main_AutoLevel)
            }
        }

        VTCompressionSessionPrepareToEncodeFrames(activeSession)
        self.compressionSession = activeSession
        self.isConfigured = true
    }

    /// Feeds a CVPixelBuffer into the hardware compression queue.
    public func encode(pixelBuffer: CVPixelBuffer, pts: CMTime, duration: CMTime) {
        lock.lock()
        guard let session = compressionSession else {
            lock.unlock()
            return
        }
        let shouldForceKeyframe = forceNextKeyframe
        if forceNextKeyframe {
            forceNextKeyframe = false
        }
        lock.unlock()

        var frameProps: CFDictionary? = nil
        if shouldForceKeyframe {
            let dict: [String: Any] = [
                kVTEncodeFrameOptionKey_ForceKeyFrame as String: true
            ]
            frameProps = dict as CFDictionary
        }

        VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: pts,
            duration: duration,
            frameProperties: frameProps,
            sourceFrameRefcon: nil,
            infoFlagsOut: nil
        )
    }

    /// Mutates the target compression bitrate dynamically in response to network congestion.
    public func setBitrate(_ targetBps: Int) {
        lock.lock()
        guard let session = compressionSession else {
            lock.unlock()
            return
        }
        lock.unlock()

        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: targetBps))
    }

    /// Forces the hardware pipeline to emit an immediate IDR keyframe.
    public func requestKeyframe() {
        lock.lock()
        defer { lock.unlock() }
        forceNextKeyframe = true
    }

    public func teardown() {
        lock.lock()
        defer { lock.unlock() }

        guard isConfigured, let session = compressionSession else { return }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        VTCompressionSessionInvalidate(session)
        self.compressionSession = nil
        self.isConfigured = false
    }

    // MARK: - Internal Output Handling

    private func handleEncodedSampleBuffer(_ sampleBuffer: CMSampleBuffer, flags: VTEncodeInfoFlags) {
        guard let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }

        // Determine if frame is an IDR Keyframe
        let isKeyframe: Bool
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
           let first = attachments.first {
            let notSync = (first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false
            isKeyframe = !notSync
        } else {
            isKeyframe = false
        }

        let ptsSeconds = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds

        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(dataBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &totalLength, dataPointerOut: &dataPointer)

        guard status == noErr, let ptr = dataPointer, totalLength > 0 else { return }

        let rawData = Data(bytes: ptr, count: totalLength)
        onEncodedData?(rawData, isKeyframe, ptsSeconds)
    }
}
