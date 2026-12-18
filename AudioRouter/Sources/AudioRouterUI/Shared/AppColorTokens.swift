import SwiftUI

public extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let red = Double((hex >> 16) & 0xff) / 255.0
        let green = Double((hex >> 8) & 0xff) / 255.0
        let blue = Double(hex & 0xff) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}

/// Hardware-grade studio design tokens for the AudioRouter mixer.
public enum AppColorTokens {
    // ── Chassis & Surfaces ──
    public static let backgroundDark = Color(hex: 0x0E1015)
    public static let surfaceGraphite = Color(hex: 0x161920)
    public static let cardSurface = Color(hex: 0x1F232C)
    public static let surfaceElevated = Color(hex: 0x1F232C)
    public static let cardBorder = Color(hex: 0x2D323F)
    public static let cardBorderSubtle = Color(hex: 0x242833)

    // ── Brand & Accents ──
    public static let accentCyan = Color(hex: 0x06B6D4)
    public static let accentCyanGlow = Color(hex: 0x22D3EE, opacity: 0.35)
    public static let accentBlue = Color(hex: 0x3B82F6)
    public static let accentGreen = Color(hex: 0x10B981)
    public static let accentAmber = Color(hex: 0xF59E0B)

    // ── LED VU Meters ──
    public static let meterGreen = Color(hex: 0x10B981)     // -60 dB to -12 dB
    public static let meterAmber = Color(hex: 0xF59E0B)     // -12 dB to -3 dB
    public static let meterOrange = Color(hex: 0xF97316)    // -3 dB to -0.5 dB
    public static let meterRed = Color(hex: 0xEF4444)       // Overload / Clipping
    public static let meterTrack = Color(hex: 0x090A0D)
    public static let peakHoldLine = Color(hex: 0xF8FAFC)

    // ── Fader Controls ──
    public static let faderTrack = Color(hex: 0x0A0B0E)
    public static let faderThumb = Color(hex: 0x333A48)
    public static let faderThumbBorder = Color(hex: 0x475163)
    public static let faderIndicator = Color(hex: 0x06B6D4)

    // ── Status & Buttons ──
    public static let muteRed = Color(hex: 0xDC2626)
    public static let muteGlow = Color(hex: 0xEF4444, opacity: 0.4)
    public static let muteInactive = Color(hex: 0x262A34)

    // ── LED Status Badges ──
    public static let statusAvailable = Color(hex: 0x10B981)
    public static let statusDormant = Color(hex: 0x64748B)
    public static let statusDegraded = Color(hex: 0xF59E0B)
    public static let statusDisconnected = Color(hex: 0xEF4444)

    // ── Text & Labels ──
    public static let textPrimary = Color(hex: 0xF1F5F9)
    public static let textSecondary = Color(hex: 0x94A3B8)
    public static let textMuted = Color(hex: 0x64748B)
}
