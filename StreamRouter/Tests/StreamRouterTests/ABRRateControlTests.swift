import XCTest
@testable import StreamRouterCore
@testable import StreamRouterCodec

final class ABRRateControlTests: XCTestCase {
    func testDynamicBitrateAdditiveIncreaseUnderNormalConditions() {
        let config = DynamicBitrateController.Config(
            minBitrateBps: 2_000_000,
            maxBitrateBps: 10_000_000,
            initialBitrateBps: 4_000_000,
            additiveIncreaseBps: 200_000
        )
        let controller = DynamicBitrateController(config: config)
        XCTAssertEqual(controller.currentBitrate, 4_000_000)

        // Feed normal constant transit times
        controller.feedTelemetry(sendTimeSeconds: 1.0, recvTimeSeconds: 1.020, packetLossRatio: 0.0)
        controller.feedTelemetry(sendTimeSeconds: 1.1, recvTimeSeconds: 1.120, packetLossRatio: 0.0)

        // Bitrate should have increased additively
        XCTAssertGreaterThan(controller.currentBitrate, 4_000_000)
    }

    func testDynamicBitrateMultiplicativeDecreaseUnderCongestion() {
        let config = DynamicBitrateController.Config(
            minBitrateBps: 1_000_000,
            maxBitrateBps: 10_000_000,
            initialBitrateBps: 6_000_000,
            multiplicativeDecreaseFactor: 0.85,
            overuseThresholdSeconds: 0.005,
            kalmanGain: 0.5
        )
        let controller = DynamicBitrateController(config: config)

        // Feed increasing arrival delay (queue building up)
        controller.feedTelemetry(sendTimeSeconds: 1.0, recvTimeSeconds: 1.020, packetLossRatio: 0.0)
        controller.feedTelemetry(sendTimeSeconds: 1.1, recvTimeSeconds: 1.180, packetLossRatio: 0.0) // +60ms delta
        controller.feedTelemetry(sendTimeSeconds: 1.2, recvTimeSeconds: 1.350, packetLossRatio: 0.0) // +70ms delta

        XCTAssertLessThan(controller.currentBitrate, 6_000_000)
    }

    func testHighPacketLossEmergencyBackoff() {
        let config = DynamicBitrateController.Config(
            minBitrateBps: 1_000_000,
            maxBitrateBps: 10_000_000,
            initialBitrateBps: 6_000_000
        )
        let controller = DynamicBitrateController(config: config)

        controller.feedTelemetry(sendTimeSeconds: 1.0, recvTimeSeconds: 1.020, packetLossRatio: 0.0)
        // Simulate 20% packet loss
        controller.feedTelemetry(sendTimeSeconds: 1.1, recvTimeSeconds: 1.120, packetLossRatio: 0.20)

        XCTAssertLessThan(controller.currentBitrate, 6_000_000)
    }
}
