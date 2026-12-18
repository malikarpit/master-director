import Foundation

// MARK: - VisualRoute

/// A visual route describes a complete path from a capture source through a processing
/// pipeline to one or more display destinations.
public struct VisualRoute: Sendable, Hashable, Identifiable {
    public let id: VisualRouteID
    public let sourceID: VisualSourceID
    public var pipelineConfig: PipelineConfiguration
    public var destinations: [DisplayOutputID]
    public var state: VisualRouteState
    public let createdAt: Date

    /// Optional recording configuration if recording is active on this route.
    public var recordingConfig: RecordingConfiguration?

    /// Whether this route is currently recording.
    public var isRecording: Bool

    public init(
        id: VisualRouteID = .generate(),
        sourceID: VisualSourceID,
        pipelineConfig: PipelineConfiguration = .passthrough,
        destinations: [DisplayOutputID] = [],
        state: VisualRouteState = .idle,
        recordingConfig: RecordingConfiguration? = nil,
        isRecording: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.sourceID = sourceID
        self.pipelineConfig = pipelineConfig
        self.destinations = destinations
        self.state = state
        self.recordingConfig = recordingConfig
        self.isRecording = isRecording
        self.createdAt = createdAt
    }
}
