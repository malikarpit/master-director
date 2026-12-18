import Foundation
import CoreImage
import CoreVideo
import CoreGraphics
import CoreMedia
import Metal
import Accelerate
import OSLog
import VisualRouterCore

private let logger = Logger(subsystem: "com.visualrouter.pipeline", category: "FrameProcessor")

// MARK: - FrameProcessor

/// Real-time GPU-accelerated pixel processing pipeline.
///
/// Applies a chain of CIFilter operations to each incoming CVPixelBuffer frame,
/// reading parameters from `AtomicPipelineParameters` without locks or allocations.
///
/// Processing stages (in order):
/// 1. Color Controls (brightness, contrast, saturation)
/// 2. Hue Rotation
/// 3. Gamma Correction
/// 4. Color Temperature
/// 5. Sharpen Luminance
/// 6. Gaussian Blur
/// 7. Bit Crush (Posterize)
/// 8. 3D LUT Color Grade
/// 9. Geometry (crop, rotate, flip, scale)
/// 10. Histogram Overlay
/// 11. Text/Image Overlay
public final class FrameProcessor: @unchecked Sendable {

    // MARK: - Properties

    /// Atomic parameters read on the render thread without locks.
    public let parameters: AtomicPipelineParameters

    /// Metal device for GPU-accelerated CIContext rendering.
    private let metalDevice: MTLDevice?
    private let ciContext: CIContext

    // Reusable CIFilter instances (avoid re-allocation per frame)
    private let colorControlsFilter: CIFilter
    private let hueFilter: CIFilter
    private let gammaFilter: CIFilter
    private let temperatureFilter: CIFilter
    private let sharpenFilter: CIFilter
    private let blurFilter: CIFilter
    private let posterizeFilter: CIFilter

    /// Optional 3D LUT filter (loaded externally).
    private var lutFilter: CIFilter?

    /// Downstream frame tap receivers.
    private weak var tapReceiver: VisualTapReceiver?

    /// Frame counter for metrics.
    private var frameCount: UInt64 = 0
    private var droppedFrameCount: UInt64 = 0
    private var lastFrameTime: CFAbsoluteTime = 0

    // Reusable output pixel buffer pool
    private var outputPixelBufferPool: CVPixelBufferPool?
    private var poolWidth: Int = 0
    private var poolHeight: Int = 0

    // MARK: - Init

    public init(parameters: AtomicPipelineParameters = AtomicPipelineParameters()) {
        self.parameters = parameters

        // Prefer Metal GPU rendering
        self.metalDevice = MTLCreateSystemDefaultDevice()
        if let device = metalDevice {
            self.ciContext = CIContext(mtlDevice: device, options: [
                .cacheIntermediates: false,
                .priorityRequestLow: false,
            ])
        } else {
            self.ciContext = CIContext(options: [.useSoftwareRenderer: false])
        }

        // Pre-allocate reusable filters
        self.colorControlsFilter = CIFilter(name: "CIColorControls")!
        self.hueFilter = CIFilter(name: "CIHueAdjust")!
        self.gammaFilter = CIFilter(name: "CIGammaAdjust")!
        self.temperatureFilter = CIFilter(name: "CITemperatureAndTint")!
        self.sharpenFilter = CIFilter(name: "CISharpenLuminance")!
        self.blurFilter = CIFilter(name: "CIGaussianBlur")!
        self.posterizeFilter = CIFilter(name: "CIColorPosterize")!

        logger.info("FrameProcessor initialized with Metal: \(self.metalDevice != nil)")
    }

    // MARK: - Configuration

    /// Sets or removes the downstream frame tap receiver.
    public func setTapReceiver(_ receiver: VisualTapReceiver?) {
        self.tapReceiver = receiver
    }

    /// Loads and caches a 3D LUT filter from a .cube file.
    public func loadLUT(from url: URL) throws {
        let loader = LUTLoader()
        self.lutFilter = try loader.loadCubeFile(at: url)
        logger.info("Loaded 3D LUT from \(url.lastPathComponent)")
    }

    /// Clears the active 3D LUT.
    public func clearLUT() {
        self.lutFilter = nil
    }

    // MARK: - Frame Processing

    /// Processes an incoming frame through the full pipeline.
    ///
    /// - Parameters:
    ///   - inputBuffer: The raw captured CVPixelBuffer.
    ///   - presentationTime: The frame's presentation timestamp.
    /// - Returns: Processed CVPixelBuffer, or nil if pipeline is bypassed.
    public func processFrame(_ inputBuffer: CVPixelBuffer, presentationTime: CMTime) -> CVPixelBuffer? {
        let startTime = CFAbsoluteTimeGetCurrent()
        let params = parameters.current()

        // Master bypass — pass through unmodified
        if !params.isEnabled {
            forwardToTap(inputBuffer, presentationTime: presentationTime)
            return inputBuffer
        }

        var image = CIImage(cvPixelBuffer: inputBuffer)
        let originalExtent = image.extent

        // ── Stage 1: Color Controls ──
        if params.brightness != 0.0 || params.contrast != 1.0 || params.saturation != 1.0 {
            colorControlsFilter.setValue(image, forKey: kCIInputImageKey)
            colorControlsFilter.setValue(params.brightness, forKey: kCIInputBrightnessKey)
            colorControlsFilter.setValue(params.contrast, forKey: kCIInputContrastKey)
            colorControlsFilter.setValue(params.saturation, forKey: kCIInputSaturationKey)
            if let output = colorControlsFilter.outputImage {
                image = output
            }
        }

        // ── Stage 2: Hue Rotation ──
        if params.hue != 0.0 {
            hueFilter.setValue(image, forKey: kCIInputImageKey)
            hueFilter.setValue(params.hue, forKey: kCIInputAngleKey)
            if let output = hueFilter.outputImage {
                image = output
            }
        }

        // ── Stage 3: Gamma Correction ──
        if params.gamma != 1.0 {
            gammaFilter.setValue(image, forKey: kCIInputImageKey)
            gammaFilter.setValue(params.gamma, forKey: "inputPower")
            if let output = gammaFilter.outputImage {
                image = output
            }
        }

        // ── Stage 4: Color Temperature ──
        if params.colorTemperature != 6500.0 {
            temperatureFilter.setValue(image, forKey: kCIInputImageKey)
            // CITemperatureAndTint uses a neutral vector; offset from 6500K
            let tempOffset = params.colorTemperature - 6500.0
            temperatureFilter.setValue(CIVector(x: CGFloat(params.colorTemperature), y: 0), forKey: "inputNeutral")
            temperatureFilter.setValue(CIVector(x: CGFloat(6500), y: 0), forKey: "inputTargetNeutral")
            _ = tempOffset // suppress warning
            if let output = temperatureFilter.outputImage {
                image = output
            }
        }

        // ── Stage 5: Sharpen ──
        if params.sharpenIntensity > 0.0 {
            sharpenFilter.setValue(image, forKey: kCIInputImageKey)
            sharpenFilter.setValue(params.sharpenIntensity, forKey: kCIInputSharpnessKey)
            if let output = sharpenFilter.outputImage {
                image = output
            }
        }

        // ── Stage 6: Blur ──
        if params.blurRadius > 0.0 {
            blurFilter.setValue(image, forKey: kCIInputImageKey)
            blurFilter.setValue(params.blurRadius, forKey: kCIInputRadiusKey)
            if let output = blurFilter.outputImage {
                image = output.cropped(to: originalExtent)
            }
        }

        // ── Stage 7: Bit Crush (Posterize) ──
        if params.isBitCrushEnabled && params.bitDepth < 8 {
            posterizeFilter.setValue(image, forKey: kCIInputImageKey)
            // CIColorPosterize levels: 2^bitDepth
            let levels = Float(1 << params.bitDepth)
            posterizeFilter.setValue(levels, forKey: "inputLevels")
            if let output = posterizeFilter.outputImage {
                image = output
            }
        }

        // ── Stage 8: 3D LUT Color Grade ──
        if let lut = lutFilter {
            lut.setValue(image, forKey: kCIInputImageKey)
            if let output = lut.outputImage {
                image = output
            }
        }

        // ── Stage 9: Geometry Transforms ──
        if params.rotation != 0.0 || params.flipHorizontal || params.flipVertical || params.scaleFactor != 1.0 {
            var transform = CGAffineTransform.identity

            // Center rotation
            let cx = originalExtent.midX
            let cy = originalExtent.midY
            if params.rotation != 0.0 {
                let radians = CGFloat(params.rotation) * .pi / 180.0
                transform = transform
                    .translatedBy(x: cx, y: cy)
                    .rotated(by: radians)
                    .translatedBy(x: -cx, y: -cy)
            }

            // Scale
            if params.scaleFactor != 1.0 {
                let s = CGFloat(params.scaleFactor)
                transform = transform
                    .translatedBy(x: cx, y: cy)
                    .scaledBy(x: s, y: s)
                    .translatedBy(x: -cx, y: -cy)
            }

            // Flips
            if params.flipHorizontal {
                transform = transform
                    .translatedBy(x: originalExtent.width, y: 0)
                    .scaledBy(x: -1, y: 1)
            }
            if params.flipVertical {
                transform = transform
                    .translatedBy(x: 0, y: originalExtent.height)
                    .scaledBy(x: 1, y: -1)
            }

            image = image.transformed(by: transform)
        }

        // ── Stage 10: Histogram Overlay ──
        if params.isHistogramEnabled {
            if let histogram = HistogramAnalyzer.generateOverlay(for: image, extent: originalExtent) {
                image = histogram.composited(over: image)
            }
        }

        // ── Render to output buffer ──
        let outputBuffer = renderToPixelBuffer(image, width: Int(originalExtent.width), height: Int(originalExtent.height))

        // ── Metrics ──
        frameCount += 1
        let elapsed = CFAbsoluteTimeGetCurrent() - startTime
        lastFrameTime = elapsed

        // ── Forward to downstream tap ──
        if let output = outputBuffer {
            forwardToTap(output, presentationTime: presentationTime)
        }

        return outputBuffer
    }

    // MARK: - Output Rendering

    private func renderToPixelBuffer(_ image: CIImage, width: Int, height: Int) -> CVPixelBuffer? {
        ensurePixelBufferPool(width: width, height: height)

        var outputBuffer: CVPixelBuffer?
        guard let pool = outputPixelBufferPool else { return nil }

        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outputBuffer)
        guard status == kCVReturnSuccess, let buffer = outputBuffer else {
            droppedFrameCount += 1
            return nil
        }

        ciContext.render(image, to: buffer)
        return buffer
    }

    private func ensurePixelBufferPool(width: Int, height: Int) {
        if poolWidth == width && poolHeight == height && outputPixelBufferPool != nil { return }

        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ]

        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool)
        outputPixelBufferPool = pool
        poolWidth = width
        poolHeight = height
    }

    // MARK: - Tap Forwarding

    private func forwardToTap(_ buffer: CVPixelBuffer, presentationTime: CMTime) {
        if parameters.current().isTapActive, let receiver = tapReceiver {
            receiver.pushFrame(buffer, presentationTime: presentationTime, sequenceNumber: frameCount)
        }
    }

    // MARK: - Metrics

    /// Returns current frame processing metrics.
    public func currentMetrics() -> FrameMetrics {
        let fps = lastFrameTime > 0 ? 1.0 / lastFrameTime : 0.0
        return FrameMetrics(
            fps: min(fps, 240),
            droppedFrames: droppedFrameCount,
            totalFramesProcessed: frameCount,
            pipelineLatencyMs: lastFrameTime * 1000.0,
            captureResolution: (poolWidth, poolHeight)
        )
    }
}
