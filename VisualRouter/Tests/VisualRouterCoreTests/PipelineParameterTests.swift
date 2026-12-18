import XCTest
import Foundation
@testable import VisualRouterCore
@testable import VisualRouterPipeline

final class PipelineParameterTests: XCTestCase {

    func testDefaultInitializationIsPassthrough() {
        let params = AtomicPipelineParameters()
        let current = params.current()

        XCTAssertEqual(current.brightness, 0.0, accuracy: 0.0001)
        XCTAssertEqual(current.contrast, 1.0, accuracy: 0.0001)
        XCTAssertEqual(current.saturation, 1.0, accuracy: 0.0001)
        XCTAssertEqual(current.hue, 0.0, accuracy: 0.0001)
        XCTAssertEqual(current.gamma, 1.0, accuracy: 0.0001)
        XCTAssertEqual(current.colorTemperature, 6500.0, accuracy: 0.1)
        XCTAssertEqual(current.sharpenIntensity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(current.blurRadius, 0.0, accuracy: 0.0001)
        XCTAssertFalse(current.isHistogramEnabled)
        XCTAssertFalse(current.isBitCrushEnabled)
        XCTAssertEqual(current.bitDepth, 8)
        XCTAssertTrue(current.isEnabled)
        XCTAssertFalse(current.isTapActive)
    }

    func testCustomConfigurationInitialization() {
        let config = PipelineConfiguration(
            brightness: 0.25,
            contrast: 1.5,
            saturation: 0.8,
            hue: 1.2,
            gamma: 1.1,
            colorTemperature: 5000.0,
            sharpenIntensity: 0.5,
            blurRadius: 4.0,
            isHistogramOverlayEnabled: true,
            isBitCrushEnabled: true,
            bitDepth: 4,
            rotation: 45.0,
            flipHorizontal: true,
            flipVertical: false,
            scaleFactor: 0.75
        )

        let params = AtomicPipelineParameters(config: config)
        let current = params.current()

        XCTAssertEqual(current.brightness, 0.25, accuracy: 0.0001)
        XCTAssertEqual(current.contrast, 1.5, accuracy: 0.0001)
        XCTAssertEqual(current.saturation, 0.8, accuracy: 0.0001)
        XCTAssertEqual(current.hue, 1.2, accuracy: 0.0001)
        XCTAssertEqual(current.gamma, 1.1, accuracy: 0.0001)
        XCTAssertEqual(current.colorTemperature, 5000.0, accuracy: 0.1)
        XCTAssertEqual(current.sharpenIntensity, 0.5, accuracy: 0.0001)
        XCTAssertEqual(current.blurRadius, 4.0, accuracy: 0.0001)
        XCTAssertTrue(current.isHistogramEnabled)
        XCTAssertTrue(current.isBitCrushEnabled)
        XCTAssertEqual(current.bitDepth, 4)
        XCTAssertEqual(current.rotation, 45.0, accuracy: 0.0001)
        XCTAssertTrue(current.flipHorizontal)
        XCTAssertFalse(current.flipVertical)
        XCTAssertEqual(current.scaleFactor, 0.75, accuracy: 0.0001)
    }

    func testAtomicUpdates() {
        let params = AtomicPipelineParameters()

        params.updateColorControls(brightness: -0.5, contrast: 2.0, saturation: 1.8)
        var current = params.current()
        XCTAssertEqual(current.brightness, -0.5, accuracy: 0.0001)
        XCTAssertEqual(current.contrast, 2.0, accuracy: 0.0001)
        XCTAssertEqual(current.saturation, 1.8, accuracy: 0.0001)

        params.updateHue(3.14)
        current = params.current()
        XCTAssertEqual(current.hue, 3.14, accuracy: 0.001)

        params.updateGamma(2.2)
        current = params.current()
        XCTAssertEqual(current.gamma, 2.2, accuracy: 0.001)

        params.updateColorTemperature(3200.0)
        current = params.current()
        XCTAssertEqual(current.colorTemperature, 3200.0, accuracy: 0.1)

        params.updateSharpen(1.2)
        params.updateBlur(15.0)
        current = params.current()
        XCTAssertEqual(current.sharpenIntensity, 1.2, accuracy: 0.001)
        XCTAssertEqual(current.blurRadius, 15.0, accuracy: 0.001)

        params.updateBitCrush(enabled: true, depth: 3)
        current = params.current()
        XCTAssertTrue(current.isBitCrushEnabled)
        XCTAssertEqual(current.bitDepth, 3)

        params.updateHistogramOverlay(enabled: true)
        current = params.current()
        XCTAssertTrue(current.isHistogramEnabled)

        params.updateGeometry(rotation: 90.0, scaleFactor: 1.5, flipH: true, flipV: true)
        current = params.current()
        XCTAssertEqual(current.rotation, 90.0, accuracy: 0.001)
        XCTAssertEqual(current.scaleFactor, 1.5, accuracy: 0.001)
        XCTAssertTrue(current.flipHorizontal)
        XCTAssertTrue(current.flipVertical)

        params.setEnabled(false)
        current = params.current()
        XCTAssertFalse(current.isEnabled)

        params.setTapActive(true)
        current = params.current()
        XCTAssertTrue(current.isTapActive)
    }

    func testApplyConfigurationBulkUpdate() {
        let params = AtomicPipelineParameters()

        let newConfig = PipelineConfiguration(
            brightness: 0.1,
            contrast: 1.2,
            saturation: 1.3,
            hue: 0.5,
            gamma: 1.2,
            colorTemperature: 7200.0,
            sharpenIntensity: 0.8,
            blurRadius: 2.5,
            isHistogramOverlayEnabled: true,
            isBitCrushEnabled: true,
            bitDepth: 5,
            rotation: 180.0,
            flipHorizontal: true,
            flipVertical: false,
            scaleFactor: 0.5
        )

        params.applyConfiguration(newConfig)
        let current = params.current()

        XCTAssertEqual(current.brightness, 0.1, accuracy: 0.0001)
        XCTAssertEqual(current.contrast, 1.2, accuracy: 0.0001)
        XCTAssertEqual(current.saturation, 1.3, accuracy: 0.0001)
        XCTAssertEqual(current.hue, 0.5, accuracy: 0.0001)
        XCTAssertEqual(current.gamma, 1.2, accuracy: 0.0001)
        XCTAssertEqual(current.colorTemperature, 7200.0, accuracy: 0.1)
        XCTAssertEqual(current.sharpenIntensity, 0.8, accuracy: 0.0001)
        XCTAssertEqual(current.blurRadius, 2.5, accuracy: 0.0001)
        XCTAssertTrue(current.isHistogramEnabled)
        XCTAssertTrue(current.isBitCrushEnabled)
        XCTAssertEqual(current.bitDepth, 5)
        XCTAssertEqual(current.rotation, 180.0, accuracy: 0.0001)
        XCTAssertTrue(current.flipHorizontal)
        XCTAssertFalse(current.flipVertical)
        XCTAssertEqual(current.scaleFactor, 0.5, accuracy: 0.0001)
    }

    func testConcurrentReadWriteThreadSafety() {
        let params = AtomicPipelineParameters()
        let iterations = 10_000
        let exp = expectation(description: "Concurrent reads and writes")
        exp.expectedFulfillmentCount = 4

        // Writer thread 1: colors
        DispatchQueue.global(qos: .userInitiated).async {
            for i in 0..<iterations {
                let f = Float(i % 100) / 100.0
                params.updateColorControls(brightness: f - 0.5, contrast: 1.0 + f, saturation: f * 2.0)
            }
            exp.fulfill()
        }

        // Writer thread 2: filters & geometry
        DispatchQueue.global(qos: .userInitiated).async {
            for i in 0..<iterations {
                let f = Float(i % 50)
                params.updateSharpen(f / 25.0)
                params.updateBitCrush(enabled: i % 2 == 0, depth: (i % 8) + 1)
            }
            exp.fulfill()
        }

        // Reader thread 1 (simulating 120 FPS render thread)
        DispatchQueue.global(qos: .userInteractive).async {
            for _ in 0..<iterations {
                let c = params.current()
                XCTAssertGreaterThanOrEqual(c.contrast, 0.0)
                XCTAssertGreaterThanOrEqual(c.bitDepth, 1)
                XCTAssertLessThanOrEqual(c.bitDepth, 8)
            }
            exp.fulfill()
        }

        // Reader thread 2
        DispatchQueue.global(qos: .userInteractive).async {
            for _ in 0..<iterations {
                let c = params.current()
                XCTAssertLessThanOrEqual(c.brightness, 1.0)
                XCTAssertGreaterThanOrEqual(c.brightness, -1.0)
            }
            exp.fulfill()
        }

        wait(for: [exp], timeout: 5.0)
    }
}
