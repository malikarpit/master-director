import Foundation
import AppKit
import CoreGraphics
import OSLog
import VisualRouterCore

private let logger = Logger(subsystem: "com.visualrouter.output", category: "Overlay")

// MARK: - OverlayWindowController

/// Manages transparent overlay windows on any connected display.
///
/// Creates borderless, transparent, always-on-top windows for compositing
/// visual data over the existing desktop. Supports text, images, grids,
/// and custom content on both built-in and external (HDMI, USB-C, AirPlay) displays.
public final class OverlayWindowController: @unchecked Sendable {

    // MARK: - State

    private var overlayWindows: [DisplayOutputID: NSWindow] = [:]
    private var contentLayers: [DisplayOutputID: CALayer] = [:]
    private var textLayers: [DisplayOutputID: CATextLayer] = [:]
    private let lock = NSLock()

    public init() {}

    // MARK: - Overlay Management

    /// Shows an overlay on the specified display.
    @MainActor
    public func showOverlay(on displayID: DisplayOutputID, config: OverlayConfiguration) {
        // Find the target screen
        guard let targetScreen = findScreen(for: displayID) else {
            logger.error("Cannot show overlay: display \(displayID) not found")
            return
        }

        // Remove existing overlay if any
        removeOverlay(from: displayID)

        // Create transparent overlay window
        let window = NSWindow(
            contentRect: targetScreen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: targetScreen
        )
        window.level = .init(Int(CGWindowLevelForKey(.overlayWindow)))
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary]
        window.alphaValue = CGFloat(config.opacity)

        // Set up content view
        let contentView = NSView(frame: targetScreen.frame)
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = CGColor.clear

        // Create content layer
        let contentLayer = CALayer()
        contentLayer.frame = contentView.bounds

        // ── Grid Overlay ──
        if config.showGrid {
            let gridLayer = createGridLayer(
                frame: contentView.bounds,
                spacing: CGFloat(config.gridSpacing)
            )
            contentLayer.addSublayer(gridLayer)
        }

        // ── Crosshair ──
        if config.showCrosshair {
            let crosshairLayer = createCrosshairLayer(frame: contentView.bounds)
            contentLayer.addSublayer(crosshairLayer)
        }

        // ── Image Overlay ──
        if let imageData = config.imageData, let image = NSImage(data: imageData) {
            let imageLayer = CALayer()
            imageLayer.contents = image
            imageLayer.contentsGravity = .resizeAspect
            imageLayer.frame = contentView.bounds
            contentLayer.addSublayer(imageLayer)
        }

        // ── Text Overlay ──
        if let text = config.text, !text.isEmpty {
            let textLayer = createTextLayer(
                text: text,
                fontSize: CGFloat(config.textSize),
                colorHex: config.textColor,
                frame: contentView.bounds
            )
            contentLayer.addSublayer(textLayer)

            lock.withLock { textLayers[displayID] = textLayer }
        }

        contentView.layer?.addSublayer(contentLayer)
        window.contentView = contentView
        window.orderFrontRegardless()

        lock.withLock {
            overlayWindows[displayID] = window
            contentLayers[displayID] = contentLayer
        }

        logger.info("Overlay shown on display \(displayID)")
    }

    /// Removes the overlay from the specified display.
    @MainActor
    public func removeOverlay(from displayID: DisplayOutputID) {
        let window: NSWindow? = lock.withLock {
            textLayers.removeValue(forKey: displayID)
            contentLayers.removeValue(forKey: displayID)
            return overlayWindows.removeValue(forKey: displayID)
        }

        window?.close()
    }

    /// Removes all active overlays.
    @MainActor
    public func removeAllOverlays() {
        let windows: [NSWindow] = lock.withLock {
            let ws = Array(overlayWindows.values)
            overlayWindows.removeAll()
            contentLayers.removeAll()
            textLayers.removeAll()
            return ws
        }

        for window in windows {
            window.close()
        }
        logger.info("All overlays removed")
    }

    /// Updates the text on an existing overlay.
    public func updateText(_ text: String, on displayID: DisplayOutputID) {
        let layer: CATextLayer? = lock.withLock { textLayers[displayID] }
        guard let layer else { return }

        DispatchQueue.main.async {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.string = text
            CATransaction.commit()
        }
    }

    /// Whether an overlay is active on the specified display.
    public func isOverlayActive(on displayID: DisplayOutputID) -> Bool {
        lock.withLock { overlayWindows[displayID] != nil }
    }

    // MARK: - Private Layer Creation

    private func findScreen(for displayID: DisplayOutputID) -> NSScreen? {
        return NSScreen.screens.first { screen in
            let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
            return screenNumber == displayID.rawValue
        }
    }

    private func createGridLayer(frame: CGRect, spacing: CGFloat) -> CAShapeLayer {
        let gridLayer = CAShapeLayer()
        gridLayer.frame = frame

        let path = CGMutablePath()

        // Vertical lines
        var x: CGFloat = spacing
        while x < frame.width {
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: frame.height))
            x += spacing
        }

        // Horizontal lines
        var y: CGFloat = spacing
        while y < frame.height {
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: frame.width, y: y))
            y += spacing
        }

        gridLayer.path = path
        gridLayer.strokeColor = CGColor(red: 1, green: 1, blue: 1, alpha: 0.3)
        gridLayer.lineWidth = 0.5
        gridLayer.fillColor = nil

        return gridLayer
    }

    private func createCrosshairLayer(frame: CGRect) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.frame = frame

        let path = CGMutablePath()
        let cx = frame.midX
        let cy = frame.midY
        let size: CGFloat = 40

        // Horizontal
        path.move(to: CGPoint(x: cx - size, y: cy))
        path.addLine(to: CGPoint(x: cx + size, y: cy))

        // Vertical
        path.move(to: CGPoint(x: cx, y: cy - size))
        path.addLine(to: CGPoint(x: cx, y: cy + size))

        layer.path = path
        layer.strokeColor = CGColor(red: 1, green: 0, blue: 0, alpha: 0.8)
        layer.lineWidth = 1.5
        layer.fillColor = nil

        return layer
    }

    private func createTextLayer(text: String, fontSize: CGFloat, colorHex: String, frame: CGRect) -> CATextLayer {
        let textLayer = CATextLayer()
        textLayer.string = text
        textLayer.fontSize = fontSize
        textLayer.foregroundColor = parseHexColor(colorHex)
        textLayer.alignmentMode = .right
        textLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        textLayer.isWrapped = true

        let textWidth = frame.width * 0.4
        let textHeight = fontSize * 2
        textLayer.frame = CGRect(
            x: frame.width - textWidth - 20,
            y: 20,
            width: textWidth,
            height: textHeight
        )

        return textLayer
    }

    private func parseHexColor(_ hex: String) -> CGColor {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")

        var rgb: UInt64 = 0
        Scanner(string: hexSanitized).scanHexInt64(&rgb)

        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0

        return CGColor(red: r, green: g, blue: b, alpha: 1.0)
    }
}
