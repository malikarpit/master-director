import Foundation

/// Capabilities provided by the AudioRouter core engine on the current platform.
public struct EngineCapabilities: Sendable, Codable {
    public let nativeProcessCapture: Bool
    public let multiSourceRouting: Bool
    public let multiDestinationRouting: Bool
    public let channelMapping: Bool
    public let latencyCompensation: Bool
    public let safariIntegration: CapabilityStatus
    public let customDriver: CapabilityStatus

    public init(
        nativeProcessCapture: Bool = true,
        multiSourceRouting: Bool = true,
        multiDestinationRouting: Bool = true,
        channelMapping: Bool = true,
        latencyCompensation: Bool = true,
        safariIntegration: CapabilityStatus = .supported,
        customDriver: CapabilityStatus = .unnecessary
    ) {
        self.nativeProcessCapture = nativeProcessCapture
        self.multiSourceRouting = multiSourceRouting
        self.multiDestinationRouting = multiDestinationRouting
        self.channelMapping = channelMapping
        self.latencyCompensation = latencyCompensation
        self.safariIntegration = safariIntegration
        self.customDriver = customDriver
    }

    public static let standard = EngineCapabilities()
}

public enum CapabilityStatus: String, Codable, Sendable {
    case supported
    case unsupported
    case degraded
    case unnecessary
}

/// Capture capability profile for an individual source.
public struct CaptureCapability: Codable, Sendable {
    public let supported: Bool
    public let independentlyRoutable: Bool
    public let requiresPermission: Bool

    public init(
        supported: Bool = true,
        independentlyRoutable: Bool = true,
        requiresPermission: Bool = true
    ) {
        self.supported = supported
        self.independentlyRoutable = independentlyRoutable
        self.requiresPermission = requiresPermission
    }
}

/// Diagnostic snapshot of current engine metrics, platform resources, and security state.
public struct DiagnosticsSnapshot: Sendable, Codable {
    public let backendName: String
    public let engineStatus: String
    public let activeRouteCount: Int
    public let activeExecutors: Int
    public let activeTaps: Int
    public let activeAggregates: Int
    public let cpuUsagePercent: Double
    public let residentMemoryBytes: UInt64
    public let threadCount: Int
    public let openFileDescriptors: Int
    public let permissions: [PermissionRecord]
    public let automationEventCount: Int
    public let recentEvents: [DiagnosticEvent]
    public let engineUptimeSeconds: Double

    public init(
        backendName: String = "Native Core Audio",
        engineStatus: String = "running",
        activeRouteCount: Int = 0,
        activeExecutors: Int = 0,
        activeTaps: Int = 0,
        activeAggregates: Int = 0,
        cpuUsagePercent: Double = 0.0,
        residentMemoryBytes: UInt64 = 0,
        threadCount: Int = 1,
        openFileDescriptors: Int = 0,
        permissions: [PermissionRecord] = [],
        automationEventCount: Int = 0,
        recentEvents: [DiagnosticEvent] = [],
        engineUptimeSeconds: Double = 0.0
    ) {
        self.backendName = backendName
        self.engineStatus = engineStatus
        self.activeRouteCount = activeRouteCount
        self.activeExecutors = activeExecutors
        self.activeTaps = activeTaps
        self.activeAggregates = activeAggregates
        self.cpuUsagePercent = cpuUsagePercent
        self.residentMemoryBytes = residentMemoryBytes
        self.threadCount = threadCount
        self.openFileDescriptors = openFileDescriptors
        self.permissions = permissions
        self.automationEventCount = automationEventCount
        self.recentEvents = recentEvents
        self.engineUptimeSeconds = engineUptimeSeconds
    }
}
