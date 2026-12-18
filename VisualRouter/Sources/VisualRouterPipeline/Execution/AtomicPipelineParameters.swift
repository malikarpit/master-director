import Foundation
import Atomics
import VisualRouterCore

/// Lock-free, wait-free container for real-time visual pipeline parameters.
///
/// Mirrors the AudioRouter's `AtomicRouteParameters` pattern: control threads update
/// parameters with releasing stores, and the render thread reads them with acquiring
/// loads — zero locks, zero allocations, zero contention.
///
/// Float values are transmitted via IEEE 754 bit-punning through `ManagedAtomic<Int32>`.
public final class AtomicPipelineParameters: Sendable {

    // ── Color Adjustments ──
    private let _brightnessBits: ManagedAtomic<Int32>        // Float -1.0 to 1.0
    private let _contrastBits: ManagedAtomic<Int32>          // Float 0.0 to 4.0
    private let _saturationBits: ManagedAtomic<Int32>        // Float 0.0 to 4.0
    private let _hueBits: ManagedAtomic<Int32>               // Float 0.0 to 2π
    private let _gammaBits: ManagedAtomic<Int32>             // Float 0.1 to 5.0
    private let _colorTempBits: ManagedAtomic<Int32>         // Float 2000 to 10000

    // ── Spatial Filters ──
    private let _sharpenBits: ManagedAtomic<Int32>           // Float 0.0 to 2.0
    private let _blurRadiusBits: ManagedAtomic<Int32>        // Float 0.0 to 100.0

    // ── Effects ──
    private let _histogramEnabledBits: ManagedAtomic<Int32>  // Bool
    private let _bitCrushEnabledBits: ManagedAtomic<Int32>   // Bool
    private let _bitDepthBits: ManagedAtomic<Int32>          // Int 1-8

    // ── Geometry ──
    private let _rotationBits: ManagedAtomic<Int32>          // Float degrees
    private let _scaleFactorBits: ManagedAtomic<Int32>       // Float
    private let _flipHorizontalBits: ManagedAtomic<Int32>    // Bool
    private let _flipVerticalBits: ManagedAtomic<Int32>      // Bool

    // ── Control ──
    private let _isEnabledBits: ManagedAtomic<Int32>         // Bool — master bypass
    private let _tapActiveBits: ManagedAtomic<Int32>         // Bool — downstream tap

    // MARK: - Init

    public init(config: PipelineConfiguration = .passthrough) {
        _brightnessBits = ManagedAtomic(Self.floatToInt32(config.brightness))
        _contrastBits = ManagedAtomic(Self.floatToInt32(config.contrast))
        _saturationBits = ManagedAtomic(Self.floatToInt32(config.saturation))
        _hueBits = ManagedAtomic(Self.floatToInt32(config.hue))
        _gammaBits = ManagedAtomic(Self.floatToInt32(config.gamma))
        _colorTempBits = ManagedAtomic(Self.floatToInt32(config.colorTemperature))
        _sharpenBits = ManagedAtomic(Self.floatToInt32(config.sharpenIntensity))
        _blurRadiusBits = ManagedAtomic(Self.floatToInt32(config.blurRadius))
        _histogramEnabledBits = ManagedAtomic(config.isHistogramOverlayEnabled ? 1 : 0)
        _bitCrushEnabledBits = ManagedAtomic(config.isBitCrushEnabled ? 1 : 0)
        _bitDepthBits = ManagedAtomic(Int32(config.bitDepth))
        _rotationBits = ManagedAtomic(Self.floatToInt32(config.rotation))
        _scaleFactorBits = ManagedAtomic(Self.floatToInt32(config.scaleFactor))
        _flipHorizontalBits = ManagedAtomic(config.flipHorizontal ? 1 : 0)
        _flipVerticalBits = ManagedAtomic(config.flipVertical ? 1 : 0)
        _isEnabledBits = ManagedAtomic(1)
        _tapActiveBits = ManagedAtomic(0)
    }

    // MARK: - Read (Render Thread — Wait-Free)

    /// Reads all pipeline parameters atomically on the render thread.
    @inline(__always)
    public func current() -> (
        brightness: Float,
        contrast: Float,
        saturation: Float,
        hue: Float,
        gamma: Float,
        colorTemperature: Float,
        sharpenIntensity: Float,
        blurRadius: Float,
        isHistogramEnabled: Bool,
        isBitCrushEnabled: Bool,
        bitDepth: Int,
        rotation: Float,
        scaleFactor: Float,
        flipHorizontal: Bool,
        flipVertical: Bool,
        isEnabled: Bool,
        isTapActive: Bool
    ) {
        return (
            brightness: Self.int32ToFloat(_brightnessBits.load(ordering: .acquiring)),
            contrast: Self.int32ToFloat(_contrastBits.load(ordering: .acquiring)),
            saturation: Self.int32ToFloat(_saturationBits.load(ordering: .acquiring)),
            hue: Self.int32ToFloat(_hueBits.load(ordering: .acquiring)),
            gamma: Self.int32ToFloat(_gammaBits.load(ordering: .acquiring)),
            colorTemperature: Self.int32ToFloat(_colorTempBits.load(ordering: .acquiring)),
            sharpenIntensity: Self.int32ToFloat(_sharpenBits.load(ordering: .acquiring)),
            blurRadius: Self.int32ToFloat(_blurRadiusBits.load(ordering: .acquiring)),
            isHistogramEnabled: _histogramEnabledBits.load(ordering: .acquiring) != 0,
            isBitCrushEnabled: _bitCrushEnabledBits.load(ordering: .acquiring) != 0,
            bitDepth: Int(_bitDepthBits.load(ordering: .acquiring)),
            rotation: Self.int32ToFloat(_rotationBits.load(ordering: .acquiring)),
            scaleFactor: Self.int32ToFloat(_scaleFactorBits.load(ordering: .acquiring)),
            flipHorizontal: _flipHorizontalBits.load(ordering: .acquiring) != 0,
            flipVertical: _flipVerticalBits.load(ordering: .acquiring) != 0,
            isEnabled: _isEnabledBits.load(ordering: .acquiring) != 0,
            isTapActive: _tapActiveBits.load(ordering: .acquiring) != 0
        )
    }

    // MARK: - Write (Control Thread — Wait-Free)

    /// Updates color adjustment parameters.
    public func updateColorControls(brightness: Float, contrast: Float, saturation: Float) {
        _brightnessBits.store(Self.floatToInt32(brightness), ordering: .releasing)
        _contrastBits.store(Self.floatToInt32(contrast), ordering: .releasing)
        _saturationBits.store(Self.floatToInt32(saturation), ordering: .releasing)
    }

    /// Updates hue rotation.
    public func updateHue(_ hue: Float) {
        _hueBits.store(Self.floatToInt32(hue), ordering: .releasing)
    }

    /// Updates gamma correction.
    public func updateGamma(_ gamma: Float) {
        _gammaBits.store(Self.floatToInt32(gamma), ordering: .releasing)
    }

    /// Updates color temperature in Kelvin.
    public func updateColorTemperature(_ kelvin: Float) {
        _colorTempBits.store(Self.floatToInt32(kelvin), ordering: .releasing)
    }

    /// Updates sharpen intensity.
    public func updateSharpen(_ intensity: Float) {
        _sharpenBits.store(Self.floatToInt32(intensity), ordering: .releasing)
    }

    /// Updates blur radius.
    public func updateBlur(_ radius: Float) {
        _blurRadiusBits.store(Self.floatToInt32(radius), ordering: .releasing)
    }

    /// Toggles real-time histogram overlay.
    public func updateHistogramOverlay(enabled: Bool) {
        _histogramEnabledBits.store(enabled ? 1 : 0, ordering: .releasing)
    }

    /// Toggles bit-crush effect with specified depth.
    public func updateBitCrush(enabled: Bool, depth: Int = 4) {
        _bitCrushEnabledBits.store(enabled ? 1 : 0, ordering: .releasing)
        _bitDepthBits.store(Int32(max(1, min(8, depth))), ordering: .releasing)
    }

    /// Updates geometry transforms.
    public func updateGeometry(rotation: Float, scaleFactor: Float, flipH: Bool, flipV: Bool) {
        _rotationBits.store(Self.floatToInt32(rotation), ordering: .releasing)
        _scaleFactorBits.store(Self.floatToInt32(scaleFactor), ordering: .releasing)
        _flipHorizontalBits.store(flipH ? 1 : 0, ordering: .releasing)
        _flipVerticalBits.store(flipV ? 1 : 0, ordering: .releasing)
    }

    /// Enables or disables the entire pipeline (master bypass).
    public func setEnabled(_ enabled: Bool) {
        _isEnabledBits.store(enabled ? 1 : 0, ordering: .releasing)
    }

    /// Toggles downstream tap for recording or visualization.
    public func setTapActive(_ active: Bool) {
        _tapActiveBits.store(active ? 1 : 0, ordering: .releasing)
    }

    /// Bulk update from a PipelineConfiguration.
    public func applyConfiguration(_ config: PipelineConfiguration) {
        updateColorControls(brightness: config.brightness, contrast: config.contrast, saturation: config.saturation)
        updateHue(config.hue)
        updateGamma(config.gamma)
        updateColorTemperature(config.colorTemperature)
        updateSharpen(config.sharpenIntensity)
        updateBlur(config.blurRadius)
        updateHistogramOverlay(enabled: config.isHistogramOverlayEnabled)
        updateBitCrush(enabled: config.isBitCrushEnabled, depth: config.bitDepth)
        updateGeometry(
            rotation: config.rotation,
            scaleFactor: config.scaleFactor,
            flipH: config.flipHorizontal,
            flipV: config.flipVertical
        )
    }

    // MARK: - IEEE 754 Bit-Punning

    @inline(__always)
    private static func floatToInt32(_ value: Float) -> Int32 {
        Int32(bitPattern: value.bitPattern)
    }

    @inline(__always)
    private static func int32ToFloat(_ bits: Int32) -> Float {
        Float(bitPattern: UInt32(bitPattern: bits))
    }
}
