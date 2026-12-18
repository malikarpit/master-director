import Foundation
import CoreGraphics

// MARK: - CIFilterDescriptor

/// Describes a custom CIFilter to be inserted into the pipeline.
public struct CIFilterDescriptor: Codable, Sendable, Hashable {
    /// CIFilter name (e.g. "CISepiaTone", "CIPixellate").
    public let filterName: String

    /// Key-value parameters for the filter (values must be JSON-encodable).
    public let parameters: [String: Double]

    /// Whether this filter is currently enabled.
    public var isEnabled: Bool

    public init(filterName: String, parameters: [String: Double] = [:], isEnabled: Bool = true) {
        self.filterName = filterName
        self.parameters = parameters
        self.isEnabled = isEnabled
    }
}

// MARK: - PipelineConfiguration

/// Describes the complete pixel-processing DSP chain for a visual route.
///
/// Every parameter can be updated at runtime via atomic parameter dispatch
/// without stopping the capture stream.
public struct PipelineConfiguration: Codable, Sendable, Hashable {

    // ── Color Adjustments ──

    /// Brightness adjustment. Range: -1.0 (black) to 1.0 (white). Default: 0.0.
    public var brightness: Float

    /// Contrast adjustment. Range: 0.0 (flat) to 4.0 (extreme). Default: 1.0.
    public var contrast: Float

    /// Saturation adjustment. Range: 0.0 (grayscale) to 4.0 (oversaturated). Default: 1.0.
    public var saturation: Float

    /// Hue rotation in radians. Range: 0.0 to 2π. Default: 0.0.
    public var hue: Float

    /// Gamma correction. Range: 0.1 to 5.0. Default: 1.0.
    public var gamma: Float

    /// Color temperature in Kelvin. Range: 2000 (warm) to 10000 (cool). Default: 6500.
    public var colorTemperature: Float

    // ── Spatial Filters ──

    /// Sharpen luminance intensity. Range: 0.0 (off) to 2.0 (extreme). Default: 0.0.
    public var sharpenIntensity: Float

    /// Gaussian blur radius in pixels. Range: 0.0 (off) to 100.0. Default: 0.0.
    public var blurRadius: Float

    // ── Effects ──

    /// Custom CIFilter chain inserted after the built-in processing stages.
    public var customFilters: [CIFilterDescriptor]

    /// Path to a .cube or .3dl 3D LUT file for color grading. Nil = no LUT.
    public var lutPath: String?

    /// Whether to compute and overlay a real-time histogram.
    public var isHistogramOverlayEnabled: Bool

    /// Whether bit-crush (posterize) is active.
    public var isBitCrushEnabled: Bool

    /// Bit depth for bit-crush. Range: 1 to 8. Default: 8 (no crush).
    public var bitDepth: Int

    // ── Geometry ──

    /// Optional crop region in normalized coordinates (0.0-1.0). Nil = full frame.
    public var cropRect: CGRect?

    /// Rotation in degrees. Default: 0.0.
    public var rotation: Float

    /// Horizontal flip. Default: false.
    public var flipHorizontal: Bool

    /// Vertical flip. Default: false.
    public var flipVertical: Bool

    /// Output scale factor. 1.0 = native, 0.5 = half size. Default: 1.0.
    public var scaleFactor: Float

    // ── Overlays ──

    /// PNG/JPEG data for a watermark or overlay image. Nil = no overlay.
    public var overlayImageData: Data?

    /// Text overlay string. Nil = no text.
    public var overlayText: String?

    /// Overlay text font size. Default: 24.0.
    public var overlayTextSize: Float

    /// Overlay text color as hex (e.g. "#FFFFFF"). Default: white.
    public var overlayTextColor: String

    /// Overlay position in normalized coordinates. Default: bottom-right.
    public var overlayPosition: CGPoint

    // MARK: - Defaults

    public init(
        brightness: Float = 0.0,
        contrast: Float = 1.0,
        saturation: Float = 1.0,
        hue: Float = 0.0,
        gamma: Float = 1.0,
        colorTemperature: Float = 6500.0,
        sharpenIntensity: Float = 0.0,
        blurRadius: Float = 0.0,
        customFilters: [CIFilterDescriptor] = [],
        lutPath: String? = nil,
        isHistogramOverlayEnabled: Bool = false,
        isBitCrushEnabled: Bool = false,
        bitDepth: Int = 8,
        cropRect: CGRect? = nil,
        rotation: Float = 0.0,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false,
        scaleFactor: Float = 1.0,
        overlayImageData: Data? = nil,
        overlayText: String? = nil,
        overlayTextSize: Float = 24.0,
        overlayTextColor: String = "#FFFFFF",
        overlayPosition: CGPoint = CGPoint(x: 0.95, y: 0.05)
    ) {
        self.brightness = brightness
        self.contrast = contrast
        self.saturation = saturation
        self.hue = hue
        self.gamma = gamma
        self.colorTemperature = colorTemperature
        self.sharpenIntensity = sharpenIntensity
        self.blurRadius = blurRadius
        self.customFilters = customFilters
        self.lutPath = lutPath
        self.isHistogramOverlayEnabled = isHistogramOverlayEnabled
        self.isBitCrushEnabled = isBitCrushEnabled
        self.bitDepth = bitDepth
        self.cropRect = cropRect
        self.rotation = rotation
        self.flipHorizontal = flipHorizontal
        self.flipVertical = flipVertical
        self.scaleFactor = scaleFactor
        self.overlayImageData = overlayImageData
        self.overlayText = overlayText
        self.overlayTextSize = overlayTextSize
        self.overlayTextColor = overlayTextColor
        self.overlayPosition = overlayPosition
    }

    /// A passthrough configuration with no modifications.
    public static let passthrough = PipelineConfiguration()
}
