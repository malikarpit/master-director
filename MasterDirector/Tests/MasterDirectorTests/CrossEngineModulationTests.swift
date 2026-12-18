import XCTest
@testable import MasterDirectorConduits

final class CrossEngineModulationTests: XCTestCase {
    func testAudioFaderMusicalBallisticsModulation() {
        let matrix = ControlModulationMatrix()

        var notifiedChannel: Int?
        var notifiedGain: Float?
        matrix.onAudioGainChanged = { ch, gain in
            notifiedChannel = ch
            notifiedGain = gain
        }

        // Test 0.0 (Silence)
        matrix.modulateAudioChannel(channelIndex: 2, normalizedValue: 0.0)
        XCTAssertEqual(notifiedChannel, 2)
        XCTAssertEqual(notifiedGain, 0.0)

        // Test 1.0 (Full boost = +6dB headroom = 2.0x linear)
        matrix.modulateAudioChannel(channelIndex: 2, normalizedValue: 1.0)
        XCTAssertEqual(notifiedGain, 2.0)

        // Test 0.5 (Musical curve = 0.5^2 * 2.0 = 0.5)
        matrix.modulateAudioChannel(channelIndex: 2, normalizedValue: 0.5)
        XCTAssertEqual(notifiedGain!, 0.5, accuracy: 0.001)
    }

    func testVisualShaderUniformModulation() {
        let matrix = ControlModulationMatrix()

        // Exposure: 0.0 -> -2.0 EV, 0.5 -> 0.0 EV, 1.0 -> +2.0 EV
        matrix.modulateVisualParameter(parameter: "exposure", normalizedValue: 0.5)
        XCTAssertEqual(matrix.currentState.visualExposure, 0.0, accuracy: 0.001)

        matrix.modulateVisualParameter(parameter: "exposure", normalizedValue: 1.0)
        XCTAssertEqual(matrix.currentState.visualExposure, 2.0, accuracy: 0.001)

        // Saturation: 0.0 -> 0.0x, 0.5 -> 1.0x, 1.0 -> 2.0x
        matrix.modulateVisualParameter(parameter: "saturation", normalizedValue: 0.5)
        XCTAssertEqual(matrix.currentState.visualSaturation, 1.0, accuracy: 0.001)

        // Bitwise Crush: normalized 0.0 (maximum crush -> 1 bit), normalized 1.0 (minimum crush -> 8 bits)
        matrix.modulateVisualParameter(parameter: "crush", normalizedValue: 1.0)
        XCTAssertEqual(matrix.currentState.visualBitwiseCrush, 8)

        matrix.modulateVisualParameter(parameter: "crush", normalizedValue: 0.0)
        XCTAssertEqual(matrix.currentState.visualBitwiseCrush, 1)
    }

    func testEmergencyPanicSequence() {
        let matrix = ControlModulationMatrix()

        var panicTriggered = false
        matrix.onEmergencyPanicTriggered = {
            panicTriggered = true
        }

        matrix.triggerEmergencyPanic()
        XCTAssertTrue(panicTriggered)
        XCTAssertTrue(matrix.currentState.isEmergencyPanicActive)
        XCTAssertEqual(matrix.currentState.audioMasterGain, 0.0)

        matrix.resetPanic()
        XCTAssertFalse(matrix.currentState.isEmergencyPanicActive)
        XCTAssertEqual(matrix.currentState.audioMasterGain, 1.0)
    }
}
