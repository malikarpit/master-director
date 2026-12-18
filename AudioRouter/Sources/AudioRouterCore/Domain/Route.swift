import Foundation

/// The audio backend executing a route.
public enum AudioBackendType: String, Codable, Sendable, Hashable {
    case coreAudioProcessTap
    case screenCaptureKit
    case virtualDriver
    case simulated
}

/// A first-class route edge — connects one source to one destination with parameters.
/// Route is an immutable value type (Sendable, Codable) representing user intent and observable state.
public struct Route: Identifiable, Hashable, Codable, Sendable {
    public let id: RouteID
    public let sourceID: SourceID
    public let destinationID: DestinationID

    public var enabled: Bool
    public var gain: Float       // Unity = 1.0 (range: 0.0 ... 2.0)
    public var balance: Float    // Center = 0.0 (range: -1.0 ... +1.0)
    public var isMuted: Bool     // Real-time route output mute
    public var muteSource: Bool  // CATap muteBehavior (silence original output)

    public var channelMapping: ChannelMapping
    public var latencyCompensation: LatencyCompensation
    public var desiredState: RouteDesiredState
    public var actualState: RouteActualState
    public var failureReason: String?
    public var failureReasonCode: RouteFailureReason?

    // ── Phase 1 Route Metadata ──
    public var backend: AudioBackendType?
    public var retryCount: Int
    public var lastSuccessfulRevision: StateRevision?

    // ── Internal Platform Endpoint Caches (Optional / Backward-compatible) ──
    public var source: SourceEndpoint
    public var destination: DestinationEndpoint

    /// M11 Canonical Domain Initializer
    public init(
        id: RouteID = RouteID(),
        sourceID: SourceID,
        destinationID: DestinationID,
        enabled: Bool = true,
        gain: Float = 1.0,
        balance: Float = 0.0,
        isMuted: Bool = false,
        muteSource: Bool = true,
        channelMapping: ChannelMapping = .stereoDirect,
        latencyCompensation: LatencyCompensation = .none,
        desiredState: RouteDesiredState = .active,
        actualState: RouteActualState = .idle,
        failureReason: String? = nil,
        failureReasonCode: RouteFailureReason? = nil,
        backend: AudioBackendType? = nil,
        retryCount: Int = 0,
        lastSuccessfulRevision: StateRevision? = nil,
        source: SourceEndpoint? = nil,
        destination: DestinationEndpoint? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.destinationID = destinationID
        self.enabled = enabled
        self.gain = gain
        self.balance = balance
        self.isMuted = isMuted
        self.muteSource = muteSource
        self.channelMapping = channelMapping
        self.latencyCompensation = latencyCompensation
        self.desiredState = desiredState
        self.actualState = actualState
        self.failureReason = failureReason
        self.failureReasonCode = failureReasonCode
        self.backend = backend
        self.retryCount = retryCount
        self.lastSuccessfulRevision = lastSuccessfulRevision
        self.source = source ?? SourceEndpoint(id: sourceID.rawValue, bundleID: "unknown", displayName: "Source")
        self.destination = destination ?? DestinationEndpoint(id: destinationID.rawValue, deviceUID: "unknown", displayName: "Destination")
    }

    /// Backward-compatible Initializer from SourceEndpoint and DestinationEndpoint
    public init(
        id: RouteID = RouteID(),
        source: SourceEndpoint,
        destination: DestinationEndpoint,
        configuration: RouteConfiguration = RouteConfiguration(),
        desiredState: RouteDesiredState = .active,
        actualState: RouteActualState = .idle,
        failureReason: String? = nil,
        failureReasonCode: RouteFailureReason? = nil,
        backend: AudioBackendType? = nil,
        retryCount: Int = 0,
        lastSuccessfulRevision: StateRevision? = nil
    ) {
        self.id = id
        self.sourceID = source.sourceID
        self.destinationID = destination.destinationID
        self.enabled = configuration.isEnabled
        self.gain = configuration.gain
        self.balance = configuration.pan
        self.isMuted = configuration.isMuted
        self.muteSource = configuration.muteSource
        self.channelMapping = configuration.channelMapping
        self.latencyCompensation = .none
        self.desiredState = desiredState
        self.actualState = actualState
        self.failureReason = failureReason
        self.failureReasonCode = failureReasonCode
        self.backend = backend
        self.retryCount = retryCount
        self.lastSuccessfulRevision = lastSuccessfulRevision
        self.source = source
        self.destination = destination
    }

    // ── Lifecycle State Transitions ──

    /// Marks the route as actively executing in runtime, clearing failure states and updating tracing revision.
    public mutating func markRunning(revision: StateRevision) {
        self.actualState = .running
        self.failureReason = nil
        self.failureReasonCode = nil
        self.retryCount = 0
        self.lastSuccessfulRevision = revision
    }

    /// Marks the route as unavailable, preserving last successful revision and setting an actionable reason.
    public mutating func markUnavailable(reasonCode: RouteFailureReason, details: String? = nil) {
        self.actualState = .unavailable
        self.failureReasonCode = reasonCode
        self.failureReason = details ?? reasonCode.description
        self.retryCount += 1
    }

    /// Marks the route as cleanly stopped (e.g. user disabled), clearing failure states.
    public mutating func markStopped() {
        self.actualState = .stopped
        self.failureReason = nil
        self.failureReasonCode = nil
    }

    /// Backward-compatible bridge to RouteConfiguration
    public var configuration: RouteConfiguration {
        get {
            RouteConfiguration(
                gain: gain,
                isMuted: isMuted,
                pan: balance,
                isEnabled: enabled,
                muteSource: muteSource,
                channelMapping: channelMapping
            )
        }
        set {
            self.gain = newValue.gain
            self.isMuted = newValue.isMuted
            self.enabled = newValue.isEnabled
            self.balance = newValue.pan
            self.muteSource = newValue.muteSource
            self.channelMapping = newValue.channelMapping
        }
    }
}
