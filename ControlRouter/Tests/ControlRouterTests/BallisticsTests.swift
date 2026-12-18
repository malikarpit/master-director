import XCTest
@testable import ControlRouterCore
@testable import ControlRouterKernel

final class BallisticsTests: XCTestCase {

    func testLinearCurve() {
        let profile = ConditioningProfile(curve: .linear)
        XCTAssertEqual(BallisticsEngine.evaluate(input: 0.0, profile: profile), 0.0)
        XCTAssertEqual(BallisticsEngine.evaluate(input: 0.5, profile: profile), 0.5)
        XCTAssertEqual(BallisticsEngine.evaluate(input: 1.0, profile: profile), 1.0)
    }

    func testAudioLogarithmicUnityGainAt85Percent() {
        let profile = ConditioningProfile(curve: .audioLogarithmic)

        // At x = 0.0, output is silence (0.0)
        XCTAssertEqual(BallisticsEngine.evaluate(input: 0.0, profile: profile), 0.0)

        // At x = 0.85, output must be unity gain (1.0 = 0 dB)
        let unity = BallisticsEngine.evaluate(input: 0.85, profile: profile)
        XCTAssertEqual(unity, 1.0, accuracy: 0.01, "Audio fader curve must place exact unity gain (0 dB) at 0.85 travel")

        // At x = 1.0, output must provide +6 dB boost (~1.995 linear)
        let maxGain = BallisticsEngine.evaluate(input: 1.0, profile: profile)
        XCTAssertEqual(maxGain, 1.995, accuracy: 0.05)
    }

    func testExponentialPowerCurve() {
        let profile = ConditioningProfile(curve: .exponential(gamma: 2.0))
        // 0.5^2 = 0.25
        let result = BallisticsEngine.evaluate(input: 0.5, profile: profile)
        XCTAssertEqual(result, 0.25, accuracy: 0.001)
    }

    func testInversion() {
        let profile = ConditioningProfile(curve: .linear, isInverted: true)
        XCTAssertEqual(BallisticsEngine.evaluate(input: 0.0, profile: profile), 1.0)
        XCTAssertEqual(BallisticsEngine.evaluate(input: 1.0, profile: profile), 0.0)
        XCTAssertEqual(BallisticsEngine.evaluate(input: 0.3, profile: profile), 0.7, accuracy: 0.001)
    }

    func testCustomOutputRange() {
        let profile = ConditioningProfile(curve: .linear, outputMin: -10.0, outputMax: 10.0)
        XCTAssertEqual(BallisticsEngine.evaluate(input: 0.0, profile: profile), -10.0)
        XCTAssertEqual(BallisticsEngine.evaluate(input: 0.5, profile: profile), 0.0)
        XCTAssertEqual(BallisticsEngine.evaluate(input: 1.0, profile: profile), 10.0)
    }
}
