import XCTest
@testable import ControlRouterCore
@testable import ControlRouterKernel

final class RotaryIntegratorTests: XCTestCase {

    func testSlowLinearStepping() {
        let integrator = RotaryEncoderIntegrator()
        let portId = ControlPortID("test-dial-1")
        let profile = ConditioningProfile(encoderAcceleration: 2.5, encoderExponent: 1.5)

        integrator.reset(portId: portId, initialPosition: 0.50)

        // Slow turn: 1 tick over 1.0 second (omega = 1 tick/sec << threshold 10)
        let pos1 = integrator.integrate(ticks: 1, portId: portId, profile: profile, timestamp: 1.0)

        // 1 tick = 0.01 step
        XCTAssertEqual(pos1, 0.51, accuracy: 0.001)

        let pos2 = integrator.integrate(ticks: 1, portId: portId, profile: profile, timestamp: 2.0)
        XCTAssertEqual(pos2, 0.52, accuracy: 0.001)
    }

    func testFastRotationTriggersAcceleration() {
        let integrator = RotaryEncoderIntegrator()
        let portId = ControlPortID("test-dial-2")
        let profile = ConditioningProfile(encoderAcceleration: 3.0, encoderExponent: 1.5)

        integrator.reset(portId: portId, initialPosition: 0.10)

        // Fast flick: 20 ticks over 0.05 seconds (omega = 400 ticks/sec >> threshold 10)
        _ = integrator.integrate(ticks: 1, portId: portId, profile: profile, timestamp: 1.0)
        let acceleratedPos = integrator.integrate(ticks: 20, portId: portId, profile: profile, timestamp: 1.05)

        // Unaccelerated 20 ticks would only move 0.20 (0.10 + 0.20 = 0.30)
        // With acceleration, displacement must exceed 0.50
        XCTAssertGreaterThan(acceleratedPos, 0.50, "Fast rotary flick must engage velocity acceleration")
    }

    func testBoundaryClamping() {
        let integrator = RotaryEncoderIntegrator()
        let portId = ControlPortID("test-dial-3")
        let profile = ConditioningProfile()

        integrator.reset(portId: portId, initialPosition: 0.98)

        // Over-rotate past 1.0
        let clampedHigh = integrator.integrate(ticks: 10, portId: portId, profile: profile, timestamp: 1.0)
        XCTAssertEqual(clampedHigh, 1.0, "Encoder integration must not exceed maximum bound 1.0")

        // Over-rotate below 0.0
        integrator.reset(portId: portId, initialPosition: 0.02)
        let clampedLow = integrator.integrate(ticks: -10, portId: portId, profile: profile, timestamp: 2.0)
        XCTAssertEqual(clampedLow, 0.0, "Encoder integration must not drop below minimum bound 0.0")
    }
}
