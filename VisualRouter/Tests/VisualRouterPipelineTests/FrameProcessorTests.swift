import XCTest
import CoreVideo
import CoreMedia
import CoreImage
@testable import VisualRouterCore
@testable import VisualRouterPipeline

final class FrameProcessorTests: XCTestCase {

    // Helper: Creates a solid-color 64x64 32BGRA CVPixelBuffer
    private func makeTestPixelBuffer(width: Int = 64, height: Int = 64, blue: UInt8 = 128, green: UInt8 = 128, red: UInt8 = 128, alpha: UInt8 = 255) -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
            fatalError("Failed to create test pixel buffer")
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        if let baseAddress = CVPixelBufferGetBaseAddress(buffer) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            let ptr = baseAddress.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
            for y in 0..<height {
                let row = ptr.advanced(by: y * bytesPerRow)
                for x in 0..<width {
                    let pixel = row.advanced(by: x * 4)
                    pixel[0] = blue
                    pixel[1] = green
                    pixel[2] = red
                    pixel[3] = alpha
                }
            }
        }
        return buffer
    }

    func testPassthroughBypass() {
        let params = AtomicPipelineParameters()
        params.setEnabled(false)
        let processor = FrameProcessor(parameters: params)

        let input = makeTestPixelBuffer()
        let time = CMTime(seconds: 1.0, preferredTimescale: 600)
        let output = processor.processFrame(input, presentationTime: time)

        XCTAssertNotNil(output)
        // In bypass, input is directly returned
        XCTAssertEqual(input, output)
    }

    func testProcessFrameWithColorAdjustments() {
        let params = AtomicPipelineParameters()
        params.updateColorControls(brightness: 0.2, contrast: 1.2, saturation: 1.5)
        let processor = FrameProcessor(parameters: params)

        let input = makeTestPixelBuffer(blue: 100, green: 100, red: 100)
        let time = CMTime(seconds: 1.0, preferredTimescale: 600)
        let output = processor.processFrame(input, presentationTime: time)

        XCTAssertNotNil(output)
        XCTAssertEqual(CVPixelBufferGetWidth(output!), 64)
        XCTAssertEqual(CVPixelBufferGetHeight(output!), 64)

        let metrics = processor.currentMetrics()
        XCTAssertEqual(metrics.totalFramesProcessed, 1)
        XCTAssertGreaterThan(metrics.fps, 0)
    }

    func testProcessFrameWithBitCrush() {
        let params = AtomicPipelineParameters()
        params.updateBitCrush(enabled: true, depth: 2) // 4 color levels
        let processor = FrameProcessor(parameters: params)

        let input = makeTestPixelBuffer(blue: 155, green: 73, red: 211)
        let time = CMTime(seconds: 0.5, preferredTimescale: 600)
        let output = processor.processFrame(input, presentationTime: time)

        XCTAssertNotNil(output)
        XCTAssertEqual(CVPixelBufferGetWidth(output!), 64)
    }

    func testTapReceiverInvocation() {
        final class MockTapReceiver: VisualTapReceiver, @unchecked Sendable {
            var receivedFrames: Int = 0
            var lastSeq: UInt64 = 0
            let lock = NSLock()

            func pushFrame(_ pixelBuffer: CVPixelBuffer, presentationTime: CMTime, sequenceNumber: UInt64) {
                lock.withLock {
                    receivedFrames += 1
                    lastSeq = sequenceNumber
                }
            }
        }

        let params = AtomicPipelineParameters()
        params.setTapActive(true)
        let processor = FrameProcessor(parameters: params)
        let mockReceiver = MockTapReceiver()
        processor.setTapReceiver(mockReceiver)

        let input = makeTestPixelBuffer()
        let time = CMTime(seconds: 2.0, preferredTimescale: 600)
        _ = processor.processFrame(input, presentationTime: time)

        XCTAssertEqual(mockReceiver.lock.withLock { mockReceiver.receivedFrames }, 1)
        XCTAssertEqual(mockReceiver.lock.withLock { mockReceiver.lastSeq }, 1)
    }

    func testHistogramComputation() {
        let input = makeTestPixelBuffer(blue: 200, green: 200, red: 200)
        let ciImage = CIImage(cvPixelBuffer: input)
        let hist = HistogramAnalyzer.computeHistogram(from: ciImage, extent: ciImage.extent)

        XCTAssertNotNil(hist)
        XCTAssertEqual(hist?.count, 256)
    }

    func testHistogramOverlayGeneration() {
        let input = makeTestPixelBuffer(width: 128, height: 128)
        let ciImage = CIImage(cvPixelBuffer: input)
        let overlay = HistogramAnalyzer.generateOverlay(for: ciImage, extent: ciImage.extent)

        XCTAssertNotNil(overlay)
    }
}
