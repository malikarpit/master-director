import Foundation
import CoreMedia
import CoreVideo
import VisualRouterCore
import StreamRouterCore
import StreamRouterCodec

/// Zero-copy hardware texture conduit bridging VisualRouter Metal frame buffers directly to VideoToolbox compression sessions.
public final class VisualToVideoToolboxConduit: @unchecked Sendable {
    public var onFrameHandedOff: ((Double, Bool) -> Void)?

    private let videoEncoder: HardwareVideoEncoder
    private let lock = NSLock()
    private var totalFramesProcessed: UInt64 = 0
    private var isRunning: Bool = false

    public init(videoEncoder: HardwareVideoEncoder) {
        self.videoEncoder = videoEncoder
    }

    public func start() {
        lock.lock()
        defer { lock.unlock() }
        isRunning = true
    }

    /// Feeds a CVPixelBuffer emitted by VisualRouter directly into VideoToolbox without CPU copies.
    /// Verifies IOSurface backing for hardware unified memory sharing.
    public func handoffFrame(pixelBuffer: CVPixelBuffer, pts: CMTime, duration: CMTime) -> Bool {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return false
        }
        totalFramesProcessed += 1
        lock.unlock()

        // Check IOSurface backing for zero-copy Apple Silicon UMA texture handoff
        let ioSurface = CVPixelBufferGetIOSurface(pixelBuffer)
        let isZeroCopyIOSurface = (ioSurface != nil)

        videoEncoder.encode(pixelBuffer: pixelBuffer, pts: pts, duration: duration)
        onFrameHandedOff?(pts.seconds, isZeroCopyIOSurface)
        return isZeroCopyIOSurface
    }

    public var processedFrameCount: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return totalFramesProcessed
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        isRunning = false
    }
}
