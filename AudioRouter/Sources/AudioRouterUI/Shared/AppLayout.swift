import SwiftUI

/// Layout dimensions and responsive breakpoints for the Mixer UI.
public enum AppLayout {
    // ── Strip Dimensions ──
    public static let channelStripWidth: CGFloat = 148
    public static let destinationStripWidth: CGFloat = 164
    public static let faderHeight: CGFloat = 140
    public static let meterWidth: CGFloat = 8
    public static let cornerRadius: CGFloat = 8
    public static let cardCornerRadius: CGFloat = 6

    // ── Spacing ──
    public static let stripSpacing: CGFloat = 12
    public static let innerSpacing: CGFloat = 8

    // ── Responsive Width Breakpoints ──
    public static let compactBreakpoint: CGFloat = 800
    public static let wideBreakpoint: CGFloat = 1200
}

public enum LayoutMode: String, CaseIterable, Identifiable, Sendable {
    case compact
    case normal
    case wide

    public var id: String { rawValue }
}
