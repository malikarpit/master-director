import Foundation
import CoreGraphics
import AppKit
import OSLog
import VisualRouterCore

private let logger = Logger(subsystem: "com.visualrouter.platform", category: "DisplayEnum")

// MARK: - DisplayEnumerator

/// Enumerates connected displays and monitors hot-plug events (HDMI/USB-C/AirPlay connect/disconnect).
///
/// Uses CoreGraphics display services and NSScreen for comprehensive display detection.
public final class DisplayEnumerator: @unchecked Sendable {

    /// Callback for display configuration changes.
    public typealias DisplayChangeHandler = @Sendable ([DisplayDestination]) -> Void

    private var changeHandler: DisplayChangeHandler?
    private let lock = NSLock()

    public init() {}

    // MARK: - Enumeration

    /// Returns all currently connected display destinations.
    public func enumerateDisplays() -> [DisplayDestination] {
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)

        guard displayCount > 0 else {
            logger.warning("No active displays found")
            return []
        }

        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &displayIDs, &displayCount)

        let screens = NSScreen.screens

        var destinations: [DisplayDestination] = []

        for displayID in displayIDs {
            let width = CGDisplayPixelsWide(displayID)
            let height = CGDisplayPixelsHigh(displayID)
            let refreshRate = displayRefreshRate(displayID)
            let isMain = CGDisplayIsMain(displayID) != 0
            let isBuiltIn = CGDisplayIsBuiltin(displayID) != 0

            // Determine connection type
            let connectionType: DisplayConnectionType
            if isBuiltIn {
                connectionType = .builtIn
            } else if isAirPlayDisplay(displayID) {
                connectionType = .airplay
            } else {
                connectionType = inferConnectionType(displayID)
            }

            // Find matching NSScreen for scale factor and name
            let matchingScreen = screens.first { screen in
                let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
                return screenNumber == displayID
            }

            let scaleFactor = matchingScreen?.backingScaleFactor ?? 2.0
            let name = matchingScreen?.localizedName ?? displayName(displayID) ?? "Display \(displayID)"
            let colorSpaceName = matchingScreen?.colorSpace?.localizedName ?? "sRGB"

            let dest = DisplayDestination(
                id: DisplayOutputID(displayID),
                name: name,
                resolution: CGSize(width: width, height: height),
                refreshRate: refreshRate,
                colorSpaceName: colorSpaceName,
                connectionType: connectionType,
                isConnected: true,
                isMain: isMain,
                scaleFactor: scaleFactor
            )
            destinations.append(dest)
        }

        logger.info("Enumerated \(destinations.count) displays")
        return destinations
    }

    // MARK: - Hot-Plug Monitoring

    /// Starts monitoring for display configuration changes (connect/disconnect).
    public func startMonitoring(handler: @escaping DisplayChangeHandler) {
        lock.withLock { self.changeHandler = handler }

        CGDisplayRegisterReconfigurationCallback({ displayID, flags, userInfo in
            guard let userInfo else { return }
            let enumerator = Unmanaged<DisplayEnumerator>.fromOpaque(userInfo).takeUnretainedValue()
            let handler = enumerator.lock.withLock { enumerator.changeHandler }

            if flags.contains(.addFlag) || flags.contains(.removeFlag) || flags.contains(.enabledFlag) || flags.contains(.disabledFlag) {
                // Re-enumerate on next run loop tick to let CoreGraphics settle
                DispatchQueue.main.async {
                    let displays = enumerator.enumerateDisplays()
                    handler?(displays)
                }
            }
        }, Unmanaged.passUnretained(self).toOpaque())

        logger.info("Started display hot-plug monitoring")
    }

    /// Stops monitoring for display changes.
    public func stopMonitoring() {
        CGDisplayRemoveReconfigurationCallback({ _, _, userInfo in
            // Removal callback
        }, Unmanaged.passUnretained(self).toOpaque())

        lock.withLock { self.changeHandler = nil }
        logger.info("Stopped display hot-plug monitoring")
    }

    // MARK: - Private Helpers

    private func displayRefreshRate(_ displayID: CGDirectDisplayID) -> Double {
        guard let mode = CGDisplayCopyDisplayMode(displayID) else { return 60.0 }
        let rate = mode.refreshRate
        return rate > 0 ? rate : 60.0
    }

    private func displayName(_ displayID: CGDirectDisplayID) -> String? {
        // Use IOKit to get the display product name
        let info = CoreGraphics.CGDisplayCopyDisplayMode(displayID)
        _ = info // Placeholder — in production, use IODisplayConnect/IOServiceMatching
        return nil
    }

    private func isAirPlayDisplay(_ displayID: CGDirectDisplayID) -> Bool {
        // AirPlay displays are typically in a mirror set and not built-in
        if CGDisplayIsBuiltin(displayID) != 0 { return false }
        return CGDisplayMirrorsDisplay(displayID) != kCGNullDirectDisplay
    }

    private func inferConnectionType(_ displayID: CGDirectDisplayID) -> DisplayConnectionType {
        // Heuristic: non-built-in, non-AirPlay displays are HDMI/USB-C/Thunderbolt.
        // Full resolution requires IOKit traversal of the display connection path.
        // For now, classify as HDMI for external displays.
        if CGDisplayIsBuiltin(displayID) != 0 { return .builtIn }
        if isAirPlayDisplay(displayID) { return .airplay }
        return .hdmi
    }
}
