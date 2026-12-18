import XCTest
@testable import ControlRouterCore
@testable import ControlRouterKernel

final class SignalConditionerTests: XCTestCase {

    func testHysteresisSuppressesNoiseOscillations() {
        let conditioner = SignalConditioner()
        let portId = ControlPortID("test-pot-1")
        let profile = ConditioningProfile(hysteresisThreshold: 0.02, smoothingFactor: 0.5)

        // 1. Initial value establishes baseline
        let initial = conditioner.process(raw: 0.50, portId: portId, profile: profile)
        XCTAssertEqual(initial, 0.50)

        // 2. Micro-jitter: fluctuation of +0.01 is below threshold (0.02) -> MUST BE SUPPRESSED (nil)
        let jitter1 = conditioner.process(raw: 0.51, portId: portId, profile: profile)
        XCTAssertNil(jitter1, "Hysteresis must suppress jitter below 0.02 threshold")

        let jitter2 = conditioner.process(raw: 0.49, portId: portId, profile: profile)
        XCTAssertNil(jitter2, "Hysteresis must suppress jitter below 0.02 threshold")

        // 3. Significant deliberate move (+0.05) -> MUST PASS
        let deliberateMove = conditioner.process(raw: 0.55, portId: portId, profile: profile)
        XCTAssertNotNil(deliberateMove, "Deliberate movement exceeding threshold must pass through")
    }

    func testBoundarySnapping() {
        let conditioner = SignalConditioner()
        let portId = ControlPortID("test-fader-1")
        let profile = ConditioningProfile(hysteresisThreshold: 0.015, smoothingFactor: 1.0)

        // Values within epsilon of 0.0 must snap to exact 0.0
        let zeroSnap = conditioner.process(raw: 0.010, portId: portId, profile: profile)
        XCTAssertEqual(zeroSnap, 0.0, "Values below hysteresis threshold must snap to exact 0.0 for total silence")

        // Values within epsilon of 1.0 must snap to exact 1.0
        let unitySnap = conditioner.process(raw: 0.990, portId: portId, profile: profile)
        XCTAssertEqual(unitySnap, 1.0, "Values within hysteresis of ceiling must snap to exact 1.0")
    }

    func testExponentialSmoothingAttenuatesSteps() {
        let conditioner = SignalConditioner()
        let portId = ControlPortID("test-fader-2")
        // Smoothing factor 0.5: y[n] = 0.5 * x[n] + 0.5 * y[n-1]
        let profile = ConditioningProfile(hysteresisThreshold: 0.001, smoothingFactor: 0.5)

        _ = conditioner.process(raw: 0.0, portId: portId, profile: profile)
        let step1 = conditioner.process(raw: 1.0, portId: portId, profile: profile)!

        // First step should reach 0.5
        XCTAssertEqual(step1, 0.5, accuracy: 0.01)

        let step2 = conditioner.process(raw: 1.0, portId: portId, profile: profile)!
        // Second step should reach 0.75
        XCTAssertEqual(step2, 0.75, accuracy: 0.01)
    }
}
