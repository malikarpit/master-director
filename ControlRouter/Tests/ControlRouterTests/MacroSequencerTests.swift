import XCTest
@testable import ControlRouterCore
@testable import ControlRouterKernel

final class MacroSequencerTests: XCTestCase {

    func testSingleTapDetection() {
        let sequencer = MacroSequencer()
        let portId = ControlPortID("test-btn-1")

        // Press down
        let downResult = sequencer.handleButtonEvent(portId: portId, isPressed: true, timestamp: 1.0)
        XCTAssertNil(downResult)

        // Release at 100ms (quick tap)
        let releaseResult = sequencer.handleButtonEvent(portId: portId, isPressed: false, timestamp: 1.100)
        XCTAssertEqual(releaseResult, .singleTap)
    }

    func testDoubleTapDetection() {
        let sequencer = MacroSequencer()
        let portId = ControlPortID("test-btn-2")

        // First Tap
        _ = sequencer.handleButtonEvent(portId: portId, isPressed: true, timestamp: 1.0)
        _ = sequencer.handleButtonEvent(portId: portId, isPressed: false, timestamp: 1.050)

        // Second Tap 120ms later (within 250ms double-tap window)
        _ = sequencer.handleButtonEvent(portId: portId, isPressed: true, timestamp: 1.170)
        let doubleTap = sequencer.handleButtonEvent(portId: portId, isPressed: false, timestamp: 1.220)

        XCTAssertEqual(doubleTap, .doubleTap, "Taps within 250ms must register as double-tap")
    }

    func testLongPressDetection() {
        let sequencer = MacroSequencer()
        let portId = ControlPortID("test-btn-3")

        // Press down
        _ = sequencer.handleButtonEvent(portId: portId, isPressed: true, timestamp: 1.0)

        // Release 600ms later (> 500ms long press threshold)
        let longPress = sequencer.handleButtonEvent(portId: portId, isPressed: false, timestamp: 1.600)
        XCTAssertEqual(longPress, .longPress, "Press held longer than 500ms must register as long press")
    }

    func testChordDetection() {
        let sequencer = MacroSequencer()
        let btnA = ControlPortID("chord-btn-A")
        let btnB = ControlPortID("chord-btn-B")

        // Press Button A
        let resA = sequencer.handleButtonEvent(portId: btnA, isPressed: true, timestamp: 1.0)
        XCTAssertNil(resA)

        // Press Button B while Button A is still held down
        let resB = sequencer.handleButtonEvent(portId: btnB, isPressed: true, timestamp: 1.05)

        if case .chord(let buttons)? = resB {
            XCTAssertTrue(buttons.contains(btnA))
            XCTAssertTrue(buttons.contains(btnB))
        } else {
            XCTFail("Simultaneous button presses must trigger a chord gesture")
        }
    }
}
