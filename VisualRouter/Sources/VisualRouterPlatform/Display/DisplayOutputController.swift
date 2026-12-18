import Foundation
import AppKit
import CoreGraphics
import CoreVideo
import OSLog
import VisualRouterCore

private let logger = Logger(subsystem: "com.visualrouter.platform", category: "DisplayOutput")

// MARK: - DisplayOutputController

/// Controls what appears on external displays (HDMI, USB-C, AirPlay).
///
/// Creates and manages full-screen windows targeted at specific NSScreens,
/// and pushes processed pixel buffers to them via CALayer.contents for GPU-composited rendering.
public final class DisplayOutputController: @unchecked Sendable {

    // MARK: - State

    private var activeWindows: [DisplayOutputID: NSWindow] = [:]
    private var activeLayers: [DisplayOutputID: CALayer] = [:]
    private let lock = NSLock()

    public init() {}

    // MARK: - Display Targeting

    /// Returns the NSScreen that corresponds to a display output ID.
    public func screen(for outputID: DisplayOutputID) -> NSScreen? {
        return NSScreen.screens.first { screen in
            let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
            return screenNumber == outputID.rawValue
        }
    }

    /// Returns all available NSScreens mapped to display output IDs.
    public func allScreens() -> [(DisplayOutputID, NSScreen)] {
        return NSScreen.screens.compactMap { screen in
            guard let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
                return nil
            }
            return (DisplayOutputID(screenNumber), screen)
        }
    }

    // MARK: - Full-Screen Output

    /// Opens a full-screen borderless window on the specified display and begins presenting frames.
    @MainActor
    public func startOutput(to displayID: DisplayOutputID) throws {
        guard let targetScreen = screen(for: displayID) else {
            throw VisualCaptureError.sourceNotFound("Display \(displayID) not connected")
        }

        // Create borderless full-screen window
        let window = NSWindow(
            contentRect: targetScreen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: targetScreen
        )
        window.level = .screenSaver
        window.backgroundColor = .black
        window.isOpaque = true
        window.hasShadow = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.ignoresMouseEvents = true

        // Create content layer for GPU-accelerated frame presentation
        let contentView = NSView(frame: targetScreen.frame)
        contentView.wantsLayer = true

        let renderLayer = CALayer()
        renderLayer.frame = contentView.bounds
        renderLayer.contentsGravity = .resizeAspect
        renderLayer.backgroundColor = CGColor.black
        contentView.layer?.addSublayer(renderLayer)

        window.contentView = contentView
        window.orderFrontRegardless()

        lock.withLock {
            activeWindows[displayID] = window
            activeLayers[displayID] = renderLayer
        }

        logger.info("Started output to \(targetScreen.localizedName) (\(displayID))")
    }

    /// Pushes a processed frame to the specified display output.
    ///
    /// This method is safe to call from any thread. The layer update is dispatched
    /// to the main thread for compositing.
    public func pushFrame(_ pixelBuffer: CVPixelBuffer, to displayID: DisplayOutputID) {
        let layer: CALayer? = lock.withLock { activeLayers[displayID] }
        guard let layer else { return }

        // Create CGImage from pixel buffer for CALayer rendering
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let context = CIContext(options: [.useSoftwareRenderer: false])

        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else { return }

        DispatchQueue.main.async {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contents = cgImage
            CATransaction.commit()
        }
    }

    /// Stops output on the specified display and closes the window.
    @MainActor
    public func stopOutput(from displayID: DisplayOutputID) {
        lock.withLock {
            _ = activeLayers.removeValue(forKey: displayID)
        }

        let window: NSWindow? = lock.withLock {
            activeWindows.removeValue(forKey: displayID)
        }

        window?.close()
        logger.info("Stopped output from \(displayID)")
    }

    /// Stops all active display outputs.
    @MainActor
    public func stopAllOutputs() {
        let windows: [NSWindow] = lock.withLock {
            let ws = Array(activeWindows.values)
            activeWindows.removeAll()
            activeLayers.removeAll()
            return ws
        }

        for window in windows {
            window.close()
        }
        logger.info("Stopped all display outputs")
    }

    /// Whether output is active on the specified display.
    public func isOutputActive(on displayID: DisplayOutputID) -> Bool {
        lock.withLock { activeWindows[displayID] != nil }
    }
}
