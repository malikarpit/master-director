import XCTest
@testable import MasterDirectorClock

final class ClockSynchronizationTests: XCTestCase {
    func testUnifiedMasterClockPIDSlewClamping() {
        let clock = UnifiedMasterClock()

        // Feed small offset (0.5 ms)
        let status1 = clock.updateDriftOffset(skewSeconds: 0.0005)
        XCTAssertTrue(status1.isLocked)
        XCTAssertGreaterThan(status1.currentSlewFactor, 1.0)
        XCTAssertLessThanOrEqual(status1.currentSlewFactor, 1.0005) // Clamped to +0.05%

        // Feed negative offset (-0.5 ms)
        let status2 = clock.updateDriftOffset(skewSeconds: -0.0005)
        XCTAssertTrue(status2.isLocked)

        // Feed large offset (100 ms) -> verify strict clamping does not exceed 1.0005
        let statusLarge = clock.updateDriftOffset(skewSeconds: 0.100)
        XCTAssertFalse(statusLarge.isLocked)
        XCTAssertEqual(statusLarge.currentSlewFactor, 1.0005, accuracy: 0.00001)
    }

    func testLipSyncPhaseLockClassification() {
        let clock = UnifiedMasterClock()
        let lipSync = LipSyncPhaseLockEngine(masterClock: clock)

        // Case 1: Skew <= 1.5 ms -> phaseLocked
        _ = lipSync.updateVideoPTS(10.0010)
        let evalLocked = lipSync.updateAudioPTS(10.0005) // Skew = +0.5 ms
        XCTAssertEqual(evalLocked.state, .phaseLocked)

        // Case 2: 1.5 ms < Skew <= 15 ms -> slewing
        _ = lipSync.updateVideoPTS(10.0080)
        let evalSlewing = lipSync.updateAudioPTS(10.0000) // Skew = +8.0 ms
        XCTAssertEqual(evalSlewing.state, .slewing)

        // Case 3: Skew > 15 ms -> resyncing
        _ = lipSync.updateVideoPTS(10.0500)
        let evalResync = lipSync.updateAudioPTS(10.0000) // Skew = +50.0 ms
        XCTAssertEqual(evalResync.state, .resyncing)
    }
}
