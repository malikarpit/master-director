import Foundation
/// Lifecycle and audio activity state of an audio process.
public enum ProcessAudioState: String, Codable, Sendable {
    /// HAL process object exists and is actively streaming audio frames (`isRunning == true`).
    case active
    /// HAL process object exists and is capturable, but idle/paused (`isRunning == false`).
    case dormant
    /// Process has terminated or no HAL process object exists.
    case unavailable
}

/// Snapshot of a Core Audio process object's properties.
/// `processObjectID` is the HAL runtime key; `bundleID` is the grouping key.
public struct ProcessRecord: Identifiable, Hashable, Sendable {
    public let processObjectID: PlatformObjectHandle // HAL process handle (runtime key)
    public var pid: pid_t                            // kAudioProcessPropertyPID
    public var bundleID: BundleID?                   // kAudioProcessPropertyBundleID
    public var isRunning: Bool                       // kAudioProcessPropertyIsRunning
    public var id: PlatformObjectHandle { processObjectID }

    /// Current operational state of the process.
    public var state: ProcessAudioState {
        isRunning ? .active : .dormant
    }

    /// Whether this process can be targeted by a capture tap.
    public var isCapturable: Bool {
        true
    }

    public init(
        processObjectID: PlatformObjectHandle,
        pid: pid_t,
        bundleID: BundleID? = nil,
        isRunning: Bool = false
    ) {
        self.processObjectID = processObjectID
        self.pid = pid
        self.bundleID = bundleID
        self.isRunning = isRunning
    }
}
