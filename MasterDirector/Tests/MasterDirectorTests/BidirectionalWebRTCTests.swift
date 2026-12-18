import XCTest
@testable import StreamRouterCore
@testable import StreamRouterTransport
@testable import MasterDirectorConduits

final class BidirectionalWebRTCTests: XCTestCase {
    func testRemoteWebRTCFaderMessageDecoding() {
        let webrtc = WebRTCTransportService(config: .init(isHeadless: true))
        let matrix = ControlModulationMatrix()
        let bridge = BidirectionalWebRTCTelemetryBridge(webrtcTransport: webrtc, modulationMatrix: matrix)
        bridge.start()

        // Construct 5-byte binary packet: [ChannelIndex 2, Float 0.85]
        var packet = Data([0x02])
        var valBig = Float(0.85).bitPattern.bigEndian
        packet.append(Data(bytes: &valBig, count: 4))

        bridge.handleIncomingMessage(packet)

        let ch2Gain = matrix.currentState.audioChannelGains[2]
        XCTAssertNotNil(ch2Gain)
        // 0.85^2 * 2.0 = 1.445
        XCTAssertEqual(ch2Gain!, 0.85 * 0.85 * 2.0, accuracy: 0.01)

        bridge.stop()
    }

    func testHostTelemetry60HzSerialization() {
        let webrtc = WebRTCTransportService(config: .init(isHeadless: true))
        let matrix = ControlModulationMatrix()
        let bridge = BidirectionalWebRTCTelemetryBridge(webrtcTransport: webrtc, modulationMatrix: matrix)
        bridge.start()

        var broadcastData: Data?
        bridge.onTelemetryBroadcast = { data in
            broadcastData = data
        }

        bridge.broadcastHostTelemetry(vuLeft: 0.75, vuRight: 0.82, isProgram: true, isPreview: false)

        XCTAssertNotNil(broadcastData)
        // Expected length: 4 (Magic) + 4 (Seq) + 4 (VU_L) + 4 (VU_R) + 1 (Flags) = 17 bytes
        XCTAssertEqual(broadcastData?.count, 17)

        // Verify Magic: "TELM" (0x54, 0x45, 0x4C, 0x4D)
        XCTAssertEqual(broadcastData?[0], 0x54)
        XCTAssertEqual(broadcastData?[1], 0x45)
        XCTAssertEqual(broadcastData?[2], 0x4C)
        XCTAssertEqual(broadcastData?[3], 0x4D)

        // Verify Program flag (0x01)
        XCTAssertEqual(broadcastData?[16], 0x01)

        bridge.stop()
    }

    func testHardwareTallyStateTransitions() {
        let tally = HardwareTallyFeedbackBridge()

        var notifiedMode: HardwareTallyFeedbackBridge.TallyMode?
        var notifiedColor: HardwareTallyFeedbackBridge.TallyLEDColor?

        tally.onLEDColorChanged = { color, mode in
            notifiedColor = color
            notifiedMode = mode
        }

        // Program Mode (On-Air Red)
        tally.updateTally(isProgram: true, isPreview: false)
        XCTAssertEqual(notifiedMode, .program)
        XCTAssertEqual(notifiedColor, .programRed)

        // Preview Mode (Cued Green)
        tally.updateTally(isProgram: false, isPreview: true)
        XCTAssertEqual(notifiedMode, .preview)
        XCTAssertEqual(notifiedColor, .previewGreen)

        // Inactive Mode (Gray)
        tally.updateTally(isProgram: false, isPreview: false)
        XCTAssertEqual(notifiedMode, .inactive)
        XCTAssertEqual(notifiedColor, .inactiveGray)
    }
}
