import SwiftUI
import AppKit
import CoreImage
import CoreVideo
import Metal
import MetalKit
import VisualRouterCore
import VisualRouterPipeline

// MARK: - LivePreviewController

/// Controller managing frame delivery to the live preview view.
public final class LivePreviewController: NSObject, ObservableObject, @unchecked Sendable {
    @Published public private(set) var resolution: CGSize = .zero
    @Published public var isPaused: Bool = false

    fileprivate var currentImage: CIImage?
    fileprivate let lock = NSLock()
    fileprivate weak var metalView: MTKView?

    public override init() {
        super.init()
    }

    /// Pushes a CVPixelBuffer to the preview.
    public func pushFrame(_ pixelBuffer: CVPixelBuffer) {
        guard !isPaused else { return }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))

        lock.withLock {
            self.currentImage = image
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if self.resolution.width != width || self.resolution.height != height {
                self.resolution = CGSize(width: width, height: height)
            }
            self.metalView?.setNeedsDisplay(self.metalView?.bounds ?? .zero)
        }
    }

    /// Pushes a CIImage directly.
    public func pushImage(_ image: CIImage) {
        guard !isPaused else { return }
        let extent = image.extent

        lock.withLock {
            self.currentImage = image
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if self.resolution.width != extent.width || self.resolution.height != extent.height {
                self.resolution = extent.size
            }
            self.metalView?.setNeedsDisplay(self.metalView?.bounds ?? .zero)
        }
    }

    /// Clears the preview.
    public func clear() {
        lock.withLock { currentImage = nil }
        DispatchQueue.main.async { [weak self] in
            self?.resolution = .zero
            self?.metalView?.setNeedsDisplay(self?.metalView?.bounds ?? .zero)
        }
    }
}

// MARK: - MetalPreviewRepresentable

struct MetalPreviewRepresentable: NSViewRepresentable {
    let controller: LivePreviewController
    let aspectFit: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller, aspectFit: aspectFit)
    }

    func makeNSView(context: Context) -> MTKView {
        let device = MTLCreateSystemDefaultDevice() ?? MTLCreateSystemDefaultDevice()!
        let mtkView = MTKView(frame: .zero, device: device)
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        mtkView.framebufferOnly = false
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.clearColor = MTLClearColor(red: 0.08, green: 0.08, blue: 0.08, alpha: 1.0)
        mtkView.delegate = context.coordinator

        controller.metalView = mtkView
        return mtkView
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.aspectFit = aspectFit
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let controller: LivePreviewController
        var aspectFit: Bool
        private let metalDevice: MTLDevice?
        private let commandQueue: MTLCommandQueue?
        private let ciContext: CIContext

        init(controller: LivePreviewController, aspectFit: Bool) {
            self.controller = controller
            self.aspectFit = aspectFit
            let dev = MTLCreateSystemDefaultDevice()
            self.metalDevice = dev
            if let dev = dev {
                self.commandQueue = dev.makeCommandQueue()
                self.ciContext = CIContext(mtlDevice: dev, options: [.cacheIntermediates: false])
            } else {
                self.commandQueue = nil
                self.ciContext = CIContext(options: [.useSoftwareRenderer: false])
            }
            super.init()
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            // Handled dynamically during draw
        }

        func draw(in view: MTKView) {
            guard let image = controller.lock.withLock({ controller.currentImage }),
                  let drawable = view.currentDrawable,
                  let commandBuffer = commandQueue?.makeCommandBuffer() else {
                return
            }

            let drawableSize = view.drawableSize
            guard drawableSize.width > 0, drawableSize.height > 0 else { return }
            let destRect = CGRect(origin: .zero, size: drawableSize)

            let imageRect = image.extent
            guard imageRect.width > 0, imageRect.height > 0 else { return }

            let renderRect: CGRect
            if aspectFit {
                let imageAspect = imageRect.width / imageRect.height
                let viewAspect = destRect.width / destRect.height

                if imageAspect > viewAspect {
                    let h = destRect.width / imageAspect
                    renderRect = CGRect(x: 0, y: (destRect.height - h) / 2, width: destRect.width, height: h)
                } else {
                    let w = destRect.height * imageAspect
                    renderRect = CGRect(x: (destRect.width - w) / 2, y: 0, width: w, height: destRect.height)
                }
            } else {
                renderRect = destRect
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
}

// MARK: - LivePreviewView

/// SwiftUI view providing live GPU-rendered preview of visual stream frames.
public struct LivePreviewView: View {
    @ObservedObject public var controller: LivePreviewController

    @State private var aspectFit: Bool = true
    @State private var showGrid: Bool = false
    @State private var isHovering: Bool = false

    public init(controller: LivePreviewController) {
        self.controller = controller
    }

    public var body: some View {
        ZStack {
            // Background
            Color.black

            // Metal render surface
            MetalPreviewRepresentable(controller: controller, aspectFit: aspectFit)

            // Optional 3x3 Composition Grid
            if showGrid {
                compositionGrid
                    .allowsHitTesting(false)
            }

            // HUD Overlay controls
            VStack {
                // Top bar
                HStack {
                    if controller.resolution != .zero {
                        Text("\(Int(controller.resolution.width)) × \(Int(controller.resolution.height))")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.6))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }

                    Spacer()

                    if controller.isPaused {
                        Text("PAUSED")
                            .font(.system(size: 9, weight: .black))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.yellow.opacity(0.8))
                            .foregroundStyle(.black)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                }
                .padding(10)

                Spacer()

                // Bottom toolbar (appears on hover)
                HStack(spacing: 12) {
                    Button {
                        aspectFit.toggle()
                    } label: {
                        Image(systemName: aspectFit ? "arrow.up.left.and.arrow.down.right" : "aspectratio")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                    .help(aspectFit ? "Fill Screen" : "Fit to Screen")

                    Button {
                        showGrid.toggle()
                    } label: {
                        Image(systemName: showGrid ? "grid.circle.fill" : "grid.circle")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                    .help("Toggle Composition Grid")

                    Button {
                        controller.isPaused.toggle()
                    } label: {
                        Image(systemName: controller.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                    .help(controller.isPaused ? "Resume Preview" : "Pause Preview")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.75))
                .foregroundStyle(.white)
                .clipShape(Capsule())
                .opacity(isHovering || controller.isPaused ? 1.0 : 0.2)
                .animation(.easeInOut(duration: 0.15), value: isHovering)
                .padding(.bottom, 12)
            }
        }
        .onHover { isHovering = $0 }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
    }

    // MARK: - Composition Grid

    private var compositionGrid: some View {
        GeometryReader { geo in
            Path { path in
                let w = geo.size.width
                let h = geo.size.height

                // Vertical lines (rule of thirds)
                path.move(to: CGPoint(x: w / 3, y: 0))
                path.addLine(to: CGPoint(x: w / 3, y: h))

                path.move(to: CGPoint(x: 2 * w / 3, y: 0))
                path.addLine(to: CGPoint(x: 2 * w / 3, y: h))

                // Horizontal lines
                path.move(to: CGPoint(x: 0, y: h / 3))
                path.addLine(to: CGPoint(x: w, y: h / 3))

                path.move(to: CGPoint(x: 0, y: 2 * h / 3))
                path.addLine(to: CGPoint(x: w, y: 2 * h / 3))
            }
            .stroke(Color.white.opacity(0.25), lineWidth: 0.8)
        }
    }
}
