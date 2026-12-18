import SwiftUI

/// Standard typography tokens for the mixer control surface.
public enum AppTypography {
    public static let headline = Font.system(size: 16, weight: .bold, design: .default)
    public static let title = Font.system(size: 13, weight: .bold, design: .default)
    public static let subtitle = Font.system(size: 11, weight: .medium, design: .default)
    public static let body = Font.system(size: 12, weight: .regular, design: .default)
    public static let label = Font.system(size: 11, weight: .semibold, design: .default)
    public static let caption = Font.system(size: 10, weight: .regular, design: .default)
    public static let captionBold = Font.system(size: 10, weight: .bold, design: .default)
    public static let badge = Font.system(size: 9, weight: .bold, design: .default)

    /// Tabular monospace font for zero-jitter numeric readout (dB and sample rates).
    public static let numericReadout = Font.system(size: 10, weight: .semibold, design: .monospaced)
    public static let numericReadoutSmall = Font.system(size: 9, weight: .medium, design: .monospaced)
}
