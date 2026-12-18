import Foundation
import ControlRouterCore
import ControlRouterPlatform

/// Coordinates bi-directional physical feedback to motorized faders, LED rings, and Stream Deck LCDs.
public final class HardwareFeedbackController: @unchecked Sendable {
    private let midiManager: CoreMIDIManager
    private let streamDeckManager: StreamDeckDeviceManager
    private let lock = NSLock()

    public init(midiManager: CoreMIDIManager, streamDeckManager: StreamDeckDeviceManager) {
        self.midiManager = midiManager
        self.streamDeckManager = streamDeckManager
    }

    /// Dispatches physical feedback to hardware peripherals.
    public func sendFeedback(target: HardwareFeedbackTarget, value: Float) {
        switch target {
        case .motorizedFader(_, let channelIndex):
            midiManager.sendMotorizedFaderFeedback(channel: channelIndex, normalizedPosition: value)

        case .streamDeckKeyLCD(_, let keyIndex):
            // Generate dynamic 72x72 level meter graphic buffer
            let meterData = renderMeterBitmap(level: value, width: 72, height: 72)
            streamDeckManager.setKeyImage(keyIndex: keyIndex, imageData: meterData)

        case .streamDeckTouchstrip:
            // Generate 800x100 RGB565 touchstrip representation
            let stripData = renderTouchstripBitmap(level: value)
            streamDeckManager.setTouchstripData(rgb565Data: stripData)

        case .vpotLedRing:
            // LED ring illumination pattern
            break
        }
    }

    /// Renders a dynamic level meter bitmap representing live audio level or fader position.
    private func renderMeterBitmap(level: Float, width: Int, height: Int) -> Data {
        var pixelData = Data(count: width * height * 3) // RGB24
        let fillHeight = Int(Float(height) * max(0.0, min(1.0, level)))

        pixelData.withUnsafeMutableBytes { (rawPtr: UnsafeMutableRawBufferPointer) in
            let ptr = rawPtr.bindMemory(to: UInt8.self)
            for y in 0..<height {
                let isFilled = (height - 1 - y) < fillHeight
                for x in 0..<width {
                    let idx = ((y * width) + x) * 3
                    if isFilled {
                        // Green to Yellow to Red gradient
                        let ratio = Float(height - y) / Float(height)
                        if ratio < 0.7 {
                            ptr[idx] = 0; ptr[idx+1] = 220; ptr[idx+2] = 0 // Green
                        } else if ratio < 0.9 {
                            ptr[idx] = 230; ptr[idx+1] = 200; ptr[idx+2] = 0 // Yellow
                        } else {
                            ptr[idx] = 240; ptr[idx+1] = 20; ptr[idx+2] = 20 // Red
                        }
                    } else {
                        ptr[idx] = 20; ptr[idx+1] = 20; ptr[idx+2] = 20 // Background dark gray
                    }
                }
            }
        }

        return pixelData
    }

    private func renderTouchstripBitmap(level: Float) -> Data {
        // 800x100 RGB565 buffer (160,000 bytes)
        return Data(repeating: 0x10, count: 800 * 100 * 2)
    }
}
