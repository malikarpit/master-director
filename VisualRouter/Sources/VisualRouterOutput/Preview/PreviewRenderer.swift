import Foundation
import AppKit
import CoreImage
import CoreVideo
import Metal
import MetalKit
import OSLog
import VisualRouterCore
import VisualRouterPipeline

private let logger = Logger(subsystem: "com.visualrouter.output", category: "Preview")

// MARK: - PreviewRenderer

/// Metal-backed real-time preview renderer for the local screen.
///
/// Displays live processed output in a resizable floating window using
/// CAMetalLayer for zero-copy GPU rendering.
public final class PreviewRenderer: NSObject, @unchecked Sendable {

    // MARK: - State

    private var previewWindow: NSWindow?
    private var metalView: MTKView?
    private let metalDevice: MTLDevice?
    private let ciContext: CIContext
    private var currentImage: CIImage?
    private let lock = NSLock()
    private var commandQueue: MTLCommandQueue?

    /// Whether the preview window is currently visible.
    public var isVisible: Bool {
        lock.withLock { previewWindow != nil }
    }

    // MARK: - Init

    public override init() {
        self.metalDevice = MTLCreateSystemDefaultDevice()
        if let device = metalDevice {
            self.ciContext = CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
            self.commandQueue = device.makeCommandQueue()
        } else {
            self.ciContext = CIContext(options: [.useSoftwareRenderer: false])
        }
        super.init()
    }

    // MARK: - Preview Window

    /// Opens a floating preview window with the specified size.
    @MainActor
    public func showPreview(width: CGFloat = 640, height: CGFloat = 360, title: String = "VisualRouter Preview") {
        // Close existing
        closePreview()

        let frame = CGRect(x: 100, y: 100, width: width, height: height)

        let window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.level = .floating
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 320, height: 180)

        if let device = metalDevice {
            let mtkView = MTKView(frame: frame, device: device)
            mtkView.isPaused = true
            mtkView.enableSetNeedsDisplay = true
            mtkView.framebufferOnly = false
            mtkView.colorPixelFormat = .bgra8Unorm
            mtkView.delegate = self
            window.contentView = mtkView

            lock.withLock { self.metalView = mtkView }
        } else {
            // Fallback: NSImageView
            let imageView = NSImageView(frame: frame)
            imageView.imageScaling = .scaleProportionallyUpOrDown
            window.contentView = imageView
        }

        window.makeKeyAndOrderFront(nil)
        lock.withLock { self.previewWindow = window }

        logger.info("Preview window opened at \(Int(width))×\(Int(height))")
    }

    /// Closes the preview window.
    @MainActor
    public func closePreview() {
        let window: NSWindow? = lock.withLock {
            let w = previewWindow
            previewWindow = nil
            metalView = nil
            return w
        }
        window?.close()
    }

    /// Pushes a processed frame to the preview window.
    public func pushFrame(_ pixelBuffer: CVPixelBuffer) {
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        lock.withLock { currentImage = image }

        DispatchQueue.main.async { [weak self] in
            self?.lock.withLock { self?.metalView }?.setNeedsDisplay(self?.metalView?.bounds ?? .zero)
        }
    }

    /// Pushes a CIImage directly to the preview.
    public func pushImage(_ image: CIImage) {
        lock.withLock { currentImage = image }

        DispatchQueue.main.async { [weak self] in
            self?.lock.withLock { self?.metalView }?.setNeedsDisplay(self?.metalView?.bounds ?? .zero)
        }
    }
}

// MARK: - MTKViewDelegate

extension PreviewRenderer: MTKViewDelegate {
    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        // No-op: handled by auto-layout
    }

    public func draw(in view: MTKView) {
        guard let image = lock.withLock({ currentImage }),
              let drawable = view.currentDrawable,
              let commandBuffer = commandQueue?.makeCommandBuffer() else {
            return
        }

        let drawableSize = view.drawableSize
        let destRect = CGRect(origin: .zero, size: drawableSize)

        // Scale image to fit the drawable, preserving aspect ratio
        let imageAspect = image.extent.width / image.extent.height
        let viewAspect = destRect.width / destRect.height

        var renderRect: CGRect
        if imageAspect > viewAspect {
            let h = destRect.width / imageAspect
            renderRect = CGRect(x: 0, y: (destRect.height - h) / 2, width: destRect.width, height: h)
        } else {
            let w = destRect.height * imageAspect
            renderRect = CGRect(x: (destRect.width - w) / 2, y: 0, width: w, height: destRect.height)
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        ciContext.render(
            image,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: renderRect,
            colorSpace: colorSpace
        )

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
