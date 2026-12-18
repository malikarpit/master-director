import Foundation
import AudioRouterCore
import VisualRouterCore
import ControlRouterCore
import StreamRouterCore

/// Real-time cross-engine parameter modulation matrix linking physical and virtual hardware inputs
/// to AudioRouter DSP, VisualRouter Metal uniforms, and StreamRouter broadcast controls.
public final class ControlModulationMatrix: @unchecked Sendable {
    public struct TargetState: Sendable {
        public var audioMasterGain: Float = 1.0
        public var audioChannelGains: [Int: Float] = [:]
        public var visualExposure: Float = 0.0
        public var visualSaturation: Float = 1.0
        public var visualBitwiseCrush: Int = 8
        public var targetStreamBitrateBps: Int = 6_000_000
        public var isEmergencyPanicActive: Bool = false
    }

    public var onAudioGainChanged: ((Int, Float) -> Void)?
    public var onVisualUniformChanged: ((String, Float) -> Void)?
    public var onStreamBitrateChanged: ((Int) -> Void)?
    public var onEmergencyPanicTriggered: (() -> Void)?
    public var onMacroExecuted: ((String) -> Void)?

    private let lock = NSLock()
    private var state = TargetState()

    public init() {}

    /// Ingests a normalized control signal x in [0.0, 1.0] targeted at an audio channel fader.
    /// Implements Section 1.3 musical fader ballistics G(x) = 20 * log10(x^2) + 6.02 dB.
    public func modulateAudioChannel(channelIndex: Int, normalizedValue: Float) {
        lock.lock()
        let clamped = max(0.0, min(1.0, normalizedValue))
        // Mathematical musical fader transfer function:
        let linearGain: Float
        if clamped <= 0.001 {
            linearGain = 0.0
        } else {
            // Squared taper mapped to 0.0 to 2.0 linear multiplier (+6dB headroom)
            linearGain = clamped * clamped * 2.0
        }
        state.audioChannelGains[channelIndex] = linearGain
        lock.unlock()

        onAudioGainChanged?(channelIndex, linearGain)
    }

    /// Modulates visual shader parameter (exposure, saturation, bitwise crush) from rotary dials.
    public func modulateVisualParameter(parameter: String, normalizedValue: Float) {
        lock.lock()
        let clamped = max(0.0, min(1.0, normalizedValue))
        let mappedValue: Float
        switch parameter.lowercased() {
        case "exposure":
            // -2.0 EV to +2.0 EV
            mappedValue = -2.0 + (4.0 * clamped)
            state.visualExposure = mappedValue
        case "saturation":
            // 0.0x (monochrome) to 2.0x (hyper-saturated)
            mappedValue = clamped * 2.0
            state.visualSaturation = mappedValue
        case "crush", "bitwisecrush":
            // 1-bit up to 8-bit
            let bits = max(1, min(8, Int(1.0 + (7.0 * clamped))))
            mappedValue = Float(bits)
            state.visualBitwiseCrush = bits
        default:
            mappedValue = clamped
        }
        lock.unlock()

        onVisualUniformChanged?(parameter, mappedValue)
    }

    /// Modulates live broadcast encoding bitrate using cubic scaling curve.
    public func modulateBroadcastBitrate(normalizedValue: Float, minBps: Int = 1_000_000, maxBps: Int = 20_000_000) {
        lock.lock()
        let clamped = max(0.0, min(1.0, normalizedValue))
        // Cubic response curve: fine control low, rapid high
        let factor = clamped * clamped * clamped
        let targetBps = minBps + Int(Double(maxBps - minBps) * Double(factor))
        state.targetStreamBitrateBps = targetBps
        lock.unlock()

        onStreamBitrateChanged?(targetBps)
    }

    /// Triggers the Studio Emergency Panic Button:
    /// Pulls master audio to zero, cuts video to black, and alerts transmission.
    public func triggerEmergencyPanic() {
        lock.lock()
        state.isEmergencyPanicActive = true
        state.audioMasterGain = 0.0
        lock.unlock()

        onEmergencyPanicTriggered?()
    }

    /// Dispatches a coordinated studio macro event across all 4 engines.
    public func dispatchMacro(macroId: String) {
        onMacroExecuted?(macroId)
    }

    public var currentState: TargetState {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    public func resetPanic() {
        lock.lock()
        defer { lock.unlock() }
        state.isEmergencyPanicActive = false
        state.audioMasterGain = 1.0
    }
}
