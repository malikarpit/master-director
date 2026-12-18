import Foundation
import CoreVideo
import CoreMedia

// MARK: - VisualTapReceiver

/// Non-blocking downstream frame receiver for recording, streaming, or visualization.
///
/// The visual equivalent of AudioRouter's `AudioTapReceiver`. Implementations must be
/// non-blocking and safe to call from the capture/render thread.
public protocol VisualTapReceiver: AnyObject, Sendable {
    /// Pushes a processed frame to the receiver.
    ///
    /// - Parameters:
    ///   - pixelBuffer: The processed pixel buffer (BGRA 32-bit).
    ///   - presentationTime: The frame's presentation timestamp.
    ///   - sequenceNumber: Monotonically increasing frame sequence number.
    func pushFrame(_ pixelBuffer: CVPixelBuffer, presentationTime: CMTime, sequenceNumber: UInt64)
}
