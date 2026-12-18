import XCTest
@testable import StreamRouterCore
@testable import StreamRouterSync

final class JitterBufferTests: XCTestCase {
    func testJitterBufferReorderingAndRetrieval() {
        let jitterBuffer = AdaptiveJitterBuffer(minDelaySeconds: 0.010, maxDelaySeconds: 0.100)

        // Push out-of-order packets: 3, 1, 4, 2
        let p1 = Data([0x01])
        let p2 = Data([0x02])
        let p3 = Data([0x03])
        let p4 = Data([0x04])

        let baseTime = 100.0
        jitterBuffer.pushPacket(sequenceNumber: 3, sendTimestamp: 1.03, arrivalTimestamp: baseTime + 0.01, payload: p3)
        jitterBuffer.pushPacket(sequenceNumber: 1, sendTimestamp: 1.01, arrivalTimestamp: baseTime + 0.02, payload: p1)
        jitterBuffer.pushPacket(sequenceNumber: 4, sendTimestamp: 1.04, arrivalTimestamp: baseTime + 0.03, payload: p4)
        jitterBuffer.pushPacket(sequenceNumber: 2, sendTimestamp: 1.02, arrivalTimestamp: baseTime + 0.04, payload: p2)

        XCTAssertEqual(jitterBuffer.statistics.queuedPacketsCount, 4)

        // Advance time and verify sequentially popped: 1, 2, 3, 4
        let ready1 = jitterBuffer.popReadyPacket(currentTime: baseTime + 0.50)
        XCTAssertEqual(ready1?.sequenceNumber, 1)

        let ready2 = jitterBuffer.popReadyPacket(currentTime: baseTime + 0.50)
        XCTAssertEqual(ready2?.sequenceNumber, 2)

        let ready3 = jitterBuffer.popReadyPacket(currentTime: baseTime + 0.50)
        XCTAssertEqual(ready3?.sequenceNumber, 3)

        let ready4 = jitterBuffer.popReadyPacket(currentTime: baseTime + 0.50)
        XCTAssertEqual(ready4?.sequenceNumber, 4)

        XCTAssertEqual(jitterBuffer.statistics.queuedPacketsCount, 0)
    }

    func testJitterBufferDuplicateDiscard() {
        let jitterBuffer = AdaptiveJitterBuffer(minDelaySeconds: 0.010, maxDelaySeconds: 0.100)
        let payload = Data([0xAA])

        jitterBuffer.pushPacket(sequenceNumber: 10, sendTimestamp: 1.0, arrivalTimestamp: 10.0, payload: payload)
        _ = jitterBuffer.popReadyPacket(currentTime: 10.5)

        // Try pushing packet 10 again (duplicate/late)
        jitterBuffer.pushPacket(sequenceNumber: 10, sendTimestamp: 1.0, arrivalTimestamp: 10.6, payload: payload)
        XCTAssertEqual(jitterBuffer.statistics.droppedLatePacketsCount, 1)
    }
}
