import Foundation
import ScreenCaptureKit
import CoreVideo
import OSLog
import VisualRouterCore

private let logger = Logger(subsystem: "com.visualrouter.platform", category: "ScreenCapture")

// MARK: - CaptureFrameHandler

/// Callback signature for receiving captured frames.
public typealias CaptureFrameHandler = @Sendable (CVPixelBuffer, CMTime) -> Void

// MARK: - ScreenCaptureManager

/// Manages ScreenCaptureKit-based screen, window, and application capture.
///
/// Wraps `SCStream`, `SCShareableContent`, and `SCStreamConfiguration` to provide
/// a high-level API for capturing visual data from any source on macOS.
public final class ScreenCaptureManager: NSObject, @unchecked Sendable {

    // MARK: - State

    private var activeStream: SCStream?
    private var streamOutput: StreamOutputDelegate?
    private var frameHandler: CaptureFrameHandler?
    private let captureQueue = DispatchQueue(label: "com.visualrouter.capture", qos: .userInteractive)
    private let lock = NSLock()

    /// Whether a capture stream is currently active.
    public var isCapturing: Bool {
        lock.withLock { activeStream != nil }
    }

    // MARK: - Source Enumeration

    /// Enumerates all available visual sources (displays, windows, applications).
    public func enumerateSources() async throws -> [VisualSource] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        var sources: [VisualSource] = []

        // Displays
        for display in content.displays {
            let source = VisualSource(
                id: .display(display.displayID),
                kind: .display(displayID: display.displayID),
                name: "Display \(display.displayID)",
                frame: CGRect(x: 0, y: 0, width: CGFloat(display.width), height: CGFloat(display.height)),
                isOnScreen: true
            )
            sources.append(source)
        }

        // Windows
        for window in content.windows {
            let source = VisualSource(
                id: .window(window.windowID),
                kind: .window(windowID: window.windowID),
                name: window.title ?? "Window \(window.windowID)",
                bundleIdentifier: window.owningApplication?.bundleIdentifier,
                frame: window.frame,
                isOnScreen: window.isOnScreen,
                isActive: window.isActive
            )
            sources.append(source)
        }

        // Applications (deduplicated by bundle ID)
        var seenBundleIDs = Set<String>()
        for app in content.applications {
            let bundleID = app.bundleIdentifier
            guard !bundleID.isEmpty, !seenBundleIDs.contains(bundleID) else { continue }
            seenBundleIDs.insert(bundleID)

            let source = VisualSource(
                id: .application(pid: app.processID, bundleID: bundleID),
                kind: .application(pid: app.processID, bundleID: bundleID),
                name: app.applicationName,
                bundleIdentifier: bundleID,
                isOnScreen: true
            )
            sources.append(source)
        }

        logger.info("Enumerated \(sources.count) visual sources (\(content.displays.count) displays, \(content.windows.count) windows, \(seenBundleIDs.count) apps)")
        return sources
    }

    // MARK: - Capture Control

    /// Starts capturing from a specific source.
    ///
    /// - Parameters:
    ///   - source: The visual source to capture.
    ///   - width: Capture width in pixels. 0 = source native.
    ///   - height: Capture height in pixels. 0 = source native.
    ///   - frameRate: Target frame rate. Default: 60.
    ///   - includesCursor: Whether to include the mouse cursor. Default: true.
    ///   - handler: Callback invoked on the capture queue for each frame.
    public func startCapture(
        source: VisualSource,
        width: Int = 0,
        height: Int = 0,
        frameRate: Double = 60.0,
        includesCursor: Bool = true,
        handler: @escaping CaptureFrameHandler
    ) async throws {
        try await stopCapture()

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)

        let filter: SCContentFilter
        switch source.kind {
        case .display(let displayID):
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw VisualCaptureError.sourceNotFound("Display \(displayID) not found")
            }
            filter = SCContentFilter(display: display, excludingWindows: [])

        case .window(let windowID):
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                throw VisualCaptureError.sourceNotFound("Window \(windowID) not found")
            }
            filter = SCContentFilter(desktopIndependentWindow: window)

        case .application(let pid, _):
            guard let app = content.applications.first(where: { $0.processID == pid }) else {
                throw VisualCaptureError.sourceNotFound("Application PID \(pid) not found")
            }
            guard let display = content.displays.first else {
                throw VisualCaptureError.sourceNotFound("No display available")
            }
            filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])

        case .camera:
            throw VisualCaptureError.unsupported("Camera capture is handled via AVCaptureSession, not ScreenCaptureKit")
        }

        // Configure stream
        let config = SCStreamConfiguration()

        if width > 0 && height > 0 {
            config.width = width
            config.height = height
        } else {
            config.width = Int(source.frame.width)
            config.height = Int(source.frame.height)
        }

        // Ensure minimum dimensions
        if config.width == 0 { config.width = 1920 }
        if config.height == 0 { config.height = 1080 }

        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(frameRate))
        config.showsCursor = includesCursor
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 8

        // Create stream output delegate
        let delegate = StreamOutputDelegate(handler: handler)
        self.streamOutput = delegate
        self.frameHandler = handler

        // Create and start stream
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try stream.addStreamOutput(delegate, type: .screen, sampleHandlerQueue: captureQueue)

        try await stream.startCapture()

        lock.withLock { self.activeStream = stream }
        logger.info("Started capture from \(source.name) at \(config.width)×\(config.height) @ \(frameRate) fps")
    }

    /// Stops the current capture stream.
    public func stopCapture() async throws {
        let stream: SCStream? = lock.withLock {
            let s = self.activeStream
            self.activeStream = nil
            self.streamOutput = nil
            self.frameHandler = nil
            return s
        }

        if let stream {
            try await stream.stopCapture()
            logger.info("Stopped capture stream")
        }
    }
}

// MARK: - StreamOutputDelegate

private final class StreamOutputDelegate: NSObject, SCStreamOutput, @unchecked Sendable {
    private let handler: CaptureFrameHandler

    init(handler: @escaping CaptureFrameHandler) {
        self.handler = handler
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }

        guard let pixelBuffer = sampleBuffer.imageBuffer else { return }
        let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        handler(pixelBuffer, presentationTime)
    }
}

