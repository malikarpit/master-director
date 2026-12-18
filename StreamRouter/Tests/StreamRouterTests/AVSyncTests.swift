import XCTest
@testable import StreamRouterCore
@testable import StreamRouterSync

final class AVSyncTests: XCTestCase {
    func testAVSyncAlignmentWithinTolerance() {
        let sync = AVSyncController(toleranceSeconds: 0.0015) // 1.5 ms

        _ = sync.updateVideoPTS(10.0010)
        let status = sync.updateAudioPTS(10.0005) // Skew = +0.5 ms (within 1.5 ms)

        XCTAssertTrue(status.isAligned)
        XCTAssertEqual(status.recommendedAction, .aligned)
    }

    func testAVSyncVideoLeadsAudioAction() {
        let sync = AVSyncController(toleranceSeconds: 0.0015)

        _ = sync.updateVideoPTS(10.020)
        let status = sync.updateAudioPTS(10.000) // Skew = +20 ms

        XCTAssertFalse(status.isAligned)
        if case .delayVideo(let delay) = status.recommendedAction {
            XCTAssertEqual(delay, 0.020, accuracy: 0.0001)
        } else {
            XCTFail("Expected .delayVideo, got \(status.recommendedAction)")
        }
    }

    func testAVSyncSevereLagDropFrameAction() {
        let sync = AVSyncController(toleranceSeconds: 0.0015, maxTolerableSkewSeconds: 0.050)

        // Audio is at 10.100, Video is stuck at 10.000 (Video is 100ms behind -> Skew = -100ms)
        _ = sync.updateVideoPTS(10.000)
        let status = sync.updateAudioPTS(10.100)

        XCTAssertFalse(status.isAligned)
        XCTAssertEqual(status.recommendedAction, .dropVideoFrame)
    }

    func testPTPMasterClockServoUpdate() {
        let clock = PTPMasterClock(params: .init(kp: 0.05, ki: 0.001))

        // t1 = Master Sync Send = 100.000
        // t2 = Slave Sync Recv = 100.005 (network transit + clock offset)
        // t3 = Slave Delay_Req Send = 100.010
        // t4 = Master Delay_Req Recv = 100.015
        let theta = clock.updateServo(t1: 100.000, t2: 100.005, t3: 100.010, t4: 100.015)

        // ((t2 - t1) - (t4 - t3)) / 2 = (0.005 - 0.005) / 2 = 0.0
        XCTAssertEqual(theta, 0.0, accuracy: 0.0001)

        // Asymmetric offset test
        let theta2 = clock.updateServo(t1: 200.000, t2: 200.010, t3: 200.020, t4: 200.024)
        // ((200.010 - 200.000) - (200.024 - 200.020)) / 2 = (0.010 - 0.004) / 2 = +0.003s (3ms offset)
        XCTAssertEqual(theta2, 0.003, accuracy: 0.0001)
        XCTAssertGreaterThan(clock.currentFrequencyAdjustmentPPM, 0.0)
    }
}
