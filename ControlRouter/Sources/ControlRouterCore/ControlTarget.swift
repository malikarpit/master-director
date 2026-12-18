import Foundation

/// Target audio parameter modulation destinations in AudioRouter.
public enum AudioTargetParameter: Sendable, Equatable, Hashable {
    case routeVolume(routeId: String)
    case routePan(routeId: String)
    case routeMute(routeId: String)
    case routeBypass(routeId: String)
    case routeEqLowGain(routeId: String)
    case routeEqHighGain(routeId: String)
    case routeLimiterThreshold(routeId: String)
    case masterVolume
}

/// Target video and shader parameter modulation destinations in VisualRouter.
public enum VisualTargetParameter: Sendable, Equatable, Hashable {
    case brightness
    case contrast
    case saturation
    case hue
    case gamma
    case colorTemperature
    case bitCrushDepth
    case lutIntensity
    case activeDisplayIndex
    case captureBypass
}

/// Synthetic operating system actions targeted by Process ID.
public enum ProcessTargetAction: Sendable, Equatable, Hashable {
    case syntheticKeystroke(keyCode: UInt16, modifiers: UInt32)
    case mouseClick(normalizedX: Double, normalizedY: Double, button: UInt32)
    case mouseScroll(deltaX: Int32, deltaY: Int32)
    case hotkeyTrigger(combination: String)
}

/// Bi-directional physical hardware feedback destinations.
public enum HardwareFeedbackTarget: Sendable, Equatable, Hashable {
    case motorizedFader(deviceId: DeviceID, channelIndex: Int)
    case vpotLedRing(deviceId: DeviceID, knobIndex: Int)
    case streamDeckKeyLCD(deviceId: DeviceID, keyIndex: Int)
    case streamDeckTouchstrip(deviceId: DeviceID)
}

/// Virtual peripheral output destinations for routing to external DAWs.
public enum VirtualOutputTarget: Sendable, Equatable, Hashable {
    case virtualMidiCC(channel: UInt8, ccNumber: UInt8)
    case virtualMidiPitchBend(channel: UInt8)
    case virtualMidiNote(channel: UInt8, noteNumber: UInt8)
    case oscOutbound(path: String)
}

/// Comprehensive control destination target union.
public enum ControlTarget: Sendable, Equatable, Hashable {
    case audio(AudioTargetParameter)
    case visual(VisualTargetParameter)
    case backgroundProcess(pid: pid_t, action: ProcessTargetAction)
    case hardwareFeedback(HardwareFeedbackTarget)
    case virtualOutput(VirtualOutputTarget)

    public var targetIdentifier: TargetParameterID {
        switch self {
        case .audio(let param):
            return TargetParameterID("audio.\(param)")
        case .visual(let param):
            return TargetParameterID("visual.\(param)")
        case .backgroundProcess(let pid, let act):
            return TargetParameterID("proc.\(pid).\(act)")
        case .hardwareFeedback(let fb):
            return TargetParameterID("feedback.\(fb)")
        case .virtualOutput(let out):
            return TargetParameterID("virtual.\(out)")
        }
    }
}
