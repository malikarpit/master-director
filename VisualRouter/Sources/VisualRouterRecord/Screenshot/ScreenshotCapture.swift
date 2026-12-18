import Foundation
import CoreImage
import CoreVideo
import CoreGraphics
import UniformTypeIdentifiers
import OSLog
import VisualRouterCore

private let logger = Logger(subsystem: "com.visualrouter.record", category: "Screenshot")

// MARK: - ScreenshotCapture

/// Single-frame capture from the visual pipeline.
///
/// Grabs the current processed frame and exports it as PNG, JPEG, TIFF, or HEIF.
public final class ScreenshotCapture: Sendable {

    // CIContext is documented thread-safe for concurrent immutable rendering once constructed.
    private nonisolated(unsafe) let ciContext: CIContext

    public init() {
        self.ciContext = CIContext(options: [.useSoftwareRenderer: false])
    }

    // MARK: - Capture

    /// Captures a screenshot from a CVPixelBuffer and saves to disk.
    ///
    /// - Parameters:
    ///   - pixelBuffer: The processed frame to capture.
    ///   - outputURL: Destination file URL.
    ///   - format: Image format (.png, .jpeg, .tiff, .heif).
    ///   - quality: JPEG/HEIF quality (0.0 - 1.0). Ignored for PNG/TIFF.
    /// - Returns: The URL of the saved file.
    public func capture(
        from pixelBuffer: CVPixelBuffer,
        to outputURL: URL,
        format: ScreenshotFormat = .png,
        quality: Float = 0.9
    ) throws -> URL {
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        return try capture(from: image, to: outputURL, format: format, quality: quality)
    }

    /// Captures a screenshot from a CIImage and saves to disk.
    public func capture(
        from image: CIImage,
        to outputURL: URL,
        format: ScreenshotFormat = .png,
        quality: Float = 0.9
    ) throws -> URL {
        // Ensure output directory exists
        let directory = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let colorSpace = CGColorSpaceCreateDeviceRGB()

        switch format {
        case .png:
            guard let data = ciContext.pngRepresentation(of: image, format: .RGBA8, colorSpace: colorSpace) else {
                throw VisualCaptureError.encodingFailed("Failed to encode PNG")
            }
            try data.write(to: outputURL)

        case .jpeg:
            guard let data = ciContext.jpegRepresentation(of: image, colorSpace: colorSpace, options: [
                kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality
            ]) else {
                throw VisualCaptureError.encodingFailed("Failed to encode JPEG")
            }
            try data.write(to: outputURL)

        case .tiff:
            guard let data = ciContext.tiffRepresentation(of: image, format: .RGBA8, colorSpace: colorSpace, options: [:]) else {
                throw VisualCaptureError.encodingFailed("Failed to encode TIFF")
            }
            try data.write(to: outputURL)

        case .heif:
            guard let data = ciContext.heifRepresentation(of: image, format: .RGBA8, colorSpace: colorSpace, options: [
                kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality
            ]) else {
                throw VisualCaptureError.encodingFailed("Failed to encode HEIF")
            }
            try data.write(to: outputURL)
        }

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? Int) ?? 0
        logger.info("Screenshot saved: \(outputURL.lastPathComponent) (\(format.rawValue), \(fileSize) bytes)")

        return outputURL
    }

    /// Captures a region of interest from a frame.
    public func captureRegion(
        from pixelBuffer: CVPixelBuffer,
        region: CGRect,
        to outputURL: URL,
        format: ScreenshotFormat = .png
    ) throws -> URL {
        var image = CIImage(cvPixelBuffer: pixelBuffer)

        // Convert normalized coordinates (0-1) to pixel coordinates
        let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))

        let cropRect = CGRect(
            x: region.origin.x * width,
            y: region.origin.y * height,
            width: region.size.width * width,
            height: region.size.height * height
        )

        image = image.cropped(to: cropRect)
        return try capture(from: image, to: outputURL, format: format)
    }
}
