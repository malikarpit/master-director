import XCTest
import CoreMedia
@testable import StreamRouterCore
@testable import StreamRouterCodec

final class HardwareEncoderTests: XCTestCase {
    func testHardwareVideoEncoderInitializationAndSetup() throws {
        let descriptor = VideoStreamDescriptor(
            width: 1920,
            height: 1080,
            fps: 60.0,
            codec: .h264,
            bitrateBps: 6_000_000,
            keyframeInterval: 60
        )

        let encoder = HardwareVideoEncoder(descriptor: descriptor)
        XCTAssertNoThrow(try encoder.setup())

        encoder.setBitrate(8_000_000)
        encoder.requestKeyframe()
        encoder.teardown()
    }

    func testAudioEncoderDownmixingITU_R_BS775() {
        // 6 channels (5.1 Surround): L, R, C, LFE, Ls, Rs
        let channelCount = 6
        let frameCount = 100
        var multiChannel = [Float](repeating: 0, count: channelCount * frameCount)

        // Put full amplitude 1.0 on Center channel (index 2 in each frame)
        for i in 0..<frameCount {
            multiChannel[i * channelCount + 2] = 1.0
        }

        let (left, right) = AudioEncoder.folddownToStereo(
            multiChannelPCM: multiChannel,
            channelCount: channelCount,
            frameCount: frameCount
        )

        XCTAssertEqual(left.count, frameCount)
        XCTAssertEqual(right.count, frameCount)

        // In ITU-R BS.775, Center is folded into L and R at -3dB = 0.7071
        XCTAssertEqual(left[0], 0.70710678, accuracy: 0.001)
        XCTAssertEqual(right[0], 0.70710678, accuracy: 0.001)
    }
}
