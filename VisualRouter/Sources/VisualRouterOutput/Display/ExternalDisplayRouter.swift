import Foundation
import AppKit
import CoreImage
import CoreVideo
import OSLog
import VisualRouterCore
import VisualRouterPipeline

private let logger = Logger(subsystem: "com.visualrouter.output", category: "ExternalDisplay")

// MARK: - ExternalDisplayRouter

/// Routes processed video frames to external displays (HDMI, USB-C, AirPlay).
///
/// Creates full-screen borderless windows on target NSScreens and pushes
/// processed CVPixelBuffer frames via CALayer for GPU-composited rendering.
public final class ExternalDisplayRouter: @unchecked Sendable {

    // MARK: - State

    private var activeOutputs: [DisplayOutputID: DisplayOutput] = [:]
    private let lock = NSLock()
    private let ciContext: CIContext

    private struct DisplayOutput {
        let window: NSWindow
        let renderLayer: CALayer
        let screen: NSScreen
    }

    public init() {
        self.ciContext = CIContext(options: [.useSoftwareRenderer: false])
    }

    // MARK: - Display Routing

    /// Starts routing frames to the specified external display.
    ///
    /// Creates a full-screen window on the target screen and prepares it
    /// for receiving processed frames.
    @MainActor
    public func startRouting(to displayID: DisplayOutputID) throws {
        guard let targetScreen = findScreen(for: displayID) else {
            throw VisualOutputError.displayNotFound("Display \(displayID) not connected")
        }

        // Stop existing output if any
        stopRouting(from: displayID)

        // Create full-screen window
        let window = NSWindow(
            contentRect: targetScreen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: targetScreen
        )
        window.level = .normal
        window.backgroundColor = .black
        window.isOpaque = true
        window.hasShadow = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        // Content view with GPU-backed layer
        let contentView = NSView(frame: targetScreen.frame)
        contentView.wantsLayer = true

        let renderLayer = CALayer()
        renderLayer.frame = contentView.bounds
        renderLayer.contentsGravity = .resizeAspect
        renderLayer.backgroundColor = CGColor.black
        contentView.layer?.addSublayer(renderLayer)

        window.contentView = contentView
        window.makeKeyAndOrderFront(nil)

        // Enter full-screen on the target display
        window.toggleFullScreen(nil)

        let output = DisplayOutput(window: window, renderLayer: renderLayer, screen: targetScreen)
        lock.withLock { activeOutputs[displayID] = output }

        logger.info("Started routing to \(targetScreen.localizedName) (\(displayID))")
    }

    /// Pushes a processed frame to the target display.
    ///
    /// Thread-safe. Layer update is dispatched to main thread.
    public func pushFrame(_ pixelBuffer: CVPixelBuffer, to displayID: DisplayOutputID) {
        let output: DisplayOutput? = lock.withLock { activeOutputs[displayID] }
        guard let output else { return }

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return }

        DispatchQueue.main.async {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            output.renderLayer.contents = cgImage
            CATransaction.commit()
        }
    }

    /// Pushes a CIImage directly to the target display.
    public func pushImage(_ image: CIImage, to displayID: DisplayOutputID) {
        let output: DisplayOutput? = lock.withLock { activeOutputs[displayID] }
        guard let output else { return }

        guard let cgImage = ciContext.createCGImage(image, from: image.extent) else { return }

        DispatchQueue.main.async {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            output.renderLayer.contents = cgImage
            CATransaction.commit()
        }
    }

    /// Stops routing to the specified display.
    @MainActor
    public func stopRouting(from displayID: DisplayOutputID) {
        let output: DisplayOutput? = lock.withLock { activeOutputs.removeValue(forKey: displayID) }

        if let output {
            output.window.close()
            logger.info("Stopped routing from \(displayID)")
        }
    }

    /// Stops all active display routing.
    @MainActor
    public func stopAllRouting() {
        let outputs: [DisplayOutput] = lock.withLock {
            let os = Array(activeOutputs.values)
            activeOutputs.removeAll()
            return os
        }

        for output in outputs {
            output.window.close()
        }
        logger.info("Stopped all display routing")
    }

    /// Returns the list of displays currently receiving routed frames.
    public func activeDisplays() -> [DisplayOutputID] {
        lock.withLock { Array(activeOutputs.keys) }
    }

    /// Whether routing is active on the specified display.
    public func isRouting(to displayID: DisplayOutputID) -> Bool {
        lock.withLock { activeOutputs[displayID] != nil }
    }

    // MARK: - Helpers

    private func findScreen(for displayID: DisplayOutputID) -> NSScreen? {
        return NSScreen.screens.first { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
            return number == displayID.rawValue
        }
    }
}

// MARK: - VisualOutputError

/// Errors from the output module.
public enum VisualOutputError: Error, LocalizedError, Sendable {
    case displayNotFound(String)
    case renderingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .displayNotFound(let msg): return "Display not found: \(msg)"
        case .renderingFailed(let msg): return "Rendering failed: \(msg)"
        }
    }
}
