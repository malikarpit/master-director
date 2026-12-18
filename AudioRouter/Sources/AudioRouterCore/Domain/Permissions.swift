import Foundation

/// Five-state permission lattice for system TCC permissions.
public enum PermissionAuthorizationStatus: String, Codable, Sendable, CaseIterable {
    /// Permission has not yet been requested from the user.
    case notRequested
    /// Permission is actively granted and operational.
    case authorized
    /// The user explicitly denied permission in the OS dialog or System Settings.
    case denied
    /// Permission is restricted by system policy (e.g. Enterprise MDM / Parental Controls).
    case restricted
    /// The subsystem or communication channel is temporarily unavailable (e.g. extension socket disconnect).
    case temporarilyUnavailable

    /// True if permission is fully granted and audio operations are permitted.
    public var isOperational: Bool {
        self == .authorized
    }

    /// True if the system may prompt the user for permission without directing to System Settings.
    public var canPrompt: Bool {
        self == .notRequested
    }
}

/// The kind of system permission required by AudioRouter subsystems.
public enum PermissionKind: String, Codable, Sendable, CaseIterable {
    /// Screen Recording / System Audio Recording permission for process audio taps.
    case systemAudioCapture
    /// Microphone permission for physical audio input devices.
    case microphone
    /// Safari Extension permission for granular tab audio identity and control.
    case safariExtension
}

/// A structured record representing the current state and timestamp of a system permission.
public struct PermissionRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: PermissionKind { kind }
    public let kind: PermissionKind
    public var status: PermissionAuthorizationStatus
    public var lastChecked: Date
    public var localizedDescription: String

    public init(
        kind: PermissionKind,
        status: PermissionAuthorizationStatus,
        lastChecked: Date = Date(),
        localizedDescription: String = ""
    ) {
        self.kind = kind
        self.status = status
        self.lastChecked = lastChecked
        self.localizedDescription = localizedDescription
    }
}
