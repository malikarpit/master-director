import Foundation
import CoreImage
import CoreGraphics
import VisualRouterCore

// MARK: - HistogramAnalyzer

/// Real-time histogram computation and overlay rendering using CoreImage.
///
/// Computes per-channel (R, G, B, luminance) histograms and generates
/// a transparent overlay image for compositing onto the live frame.
public final class HistogramAnalyzer: Sendable {

    // MARK: - Histogram Computation

    /// Computes a 256-bin luminance histogram from a CIImage.
    ///
    /// - Parameters:
    ///   - image: The input CIImage to analyze.
    ///   - extent: The region to analyze.
    /// - Returns: Array of 256 normalized float values (0.0 - 1.0).
    public static func computeHistogram(from image: CIImage, extent: CGRect) -> [Float]? {
        guard let histFilter = CIFilter(name: "CIAreaHistogram") else { return nil }

        histFilter.setValue(image, forKey: kCIInputImageKey)
        histFilter.setValue(CIVector(cgRect: extent), forKey: "inputExtent")
        histFilter.setValue(256, forKey: "inputCount")
        histFilter.setValue(1.0, forKey: "inputScale")

        guard let histImage = histFilter.outputImage else { return nil }

        // Render the 256x1 histogram image to extract pixel data
        let context = CIContext(options: [.useSoftwareRenderer: false])
        let histExtent = CGRect(x: 0, y: 0, width: 256, height: 1)

        var bitmap = [UInt8](repeating: 0, count: 256 * 4) // RGBA
        context.render(histImage, toBitmap: &bitmap, rowBytes: 256 * 4, bounds: histExtent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())

        // Extract luminance channel (average of RGB)
        var histogram = [Float](repeating: 0, count: 256)
        var maxVal: Float = 0
        for i in 0..<256 {
            let r = Float(bitmap[i * 4])
            let g = Float(bitmap[i * 4 + 1])
            let b = Float(bitmap[i * 4 + 2])
            histogram[i] = (r + g + b) / 3.0
            if histogram[i] > maxVal { maxVal = histogram[i] }
        }

        // Normalize to 0.0 - 1.0
        if maxVal > 0 {
            for i in 0..<256 {
                histogram[i] /= maxVal
            }
        }

        return histogram
    }

    // MARK: - Overlay Generation

    /// Generates a semi-transparent histogram overlay CIImage.
    ///
    /// - Parameters:
    ///   - image: The source image to compute histogram from.
    ///   - extent: The full extent of the source frame.
    /// - Returns: A compositable CIImage overlay, or nil on failure.
    public static func generateOverlay(for image: CIImage, extent: CGRect) -> CIImage? {
        guard let histFilter = CIFilter(name: "CIAreaHistogram") else { return nil }

        histFilter.setValue(image, forKey: kCIInputImageKey)
        histFilter.setValue(CIVector(cgRect: extent), forKey: "inputExtent")
        histFilter.setValue(256, forKey: "inputCount")
        histFilter.setValue(1.0, forKey: "inputScale")

        guard let histData = histFilter.outputImage else { return nil }

        // Use CIHistogramDisplayFilter to render a visual histogram
        guard let displayFilter = CIFilter(name: "CIHistogramDisplayFilter") else { return nil }

        displayFilter.setValue(histData, forKey: kCIInputImageKey)
        displayFilter.setValue(100.0, forKey: "inputHeight")
        displayFilter.setValue(1.0, forKey: "inputHighLimit")
        displayFilter.setValue(0.0, forKey: "inputLowLimit")

        guard var overlay = displayFilter.outputImage else { return nil }

        // Scale and position overlay in bottom-left corner with padding
        let overlayWidth: CGFloat = 256
        let overlayHeight: CGFloat = 100
        let padding: CGFloat = 20

        let scaleX = (extent.width * 0.3) / overlayWidth
        let scaleY = (extent.height * 0.15) / overlayHeight
        let scale = min(scaleX, scaleY)

        let transform = CGAffineTransform(scaleX: scale, y: scale)
            .translatedBy(x: padding / scale, y: padding / scale)
        overlay = overlay.transformed(by: transform)

        // Apply semi-transparency
        if let alphaFilter = CIFilter(name: "CIColorMatrix") {
            alphaFilter.setValue(overlay, forKey: kCIInputImageKey)
            alphaFilter.setValue(CIVector(x: 0, y: 0, z: 0, w: 0.7), forKey: "inputAVector")
            if let transparent = alphaFilter.outputImage {
                overlay = transparent
            }
        }

        return overlay
    }

    // MARK: - Per-Channel Histograms

    /// Computes separate R, G, B histograms.
    ///
    /// - Returns: Tuple of (red, green, blue) histogram arrays, each 256 bins.
    public static func computeRGBHistograms(from image: CIImage, extent: CGRect) -> (red: [Float], green: [Float], blue: [Float])? {
        guard let histFilter = CIFilter(name: "CIAreaHistogram") else { return nil }

        histFilter.setValue(image, forKey: kCIInputImageKey)
        histFilter.setValue(CIVector(cgRect: extent), forKey: "inputExtent")
        histFilter.setValue(256, forKey: "inputCount")
        histFilter.setValue(1.0, forKey: "inputScale")

        guard let histImage = histFilter.outputImage else { return nil }

        let context = CIContext(options: [.useSoftwareRenderer: false])
        let histExtent = CGRect(x: 0, y: 0, width: 256, height: 1)

        var bitmap = [UInt8](repeating: 0, count: 256 * 4)
        context.render(histImage, toBitmap: &bitmap, rowBytes: 256 * 4, bounds: histExtent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())

        var red = [Float](repeating: 0, count: 256)
        var green = [Float](repeating: 0, count: 256)
        var blue = [Float](repeating: 0, count: 256)

        var maxR: Float = 0, maxG: Float = 0, maxB: Float = 0
        for i in 0..<256 {
            red[i] = Float(bitmap[i * 4])
            green[i] = Float(bitmap[i * 4 + 1])
            blue[i] = Float(bitmap[i * 4 + 2])
            if red[i] > maxR { maxR = red[i] }
            if green[i] > maxG { maxG = green[i] }
            if blue[i] > maxB { maxB = blue[i] }
        }

        // Normalize
        if maxR > 0 { for i in 0..<256 { red[i] /= maxR } }
        if maxG > 0 { for i in 0..<256 { green[i] /= maxG } }
        if maxB > 0 { for i in 0..<256 { blue[i] /= maxB } }

        return (red, green, blue)
    }
}
