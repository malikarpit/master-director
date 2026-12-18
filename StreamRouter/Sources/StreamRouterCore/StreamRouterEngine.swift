import Foundation

/// Real-time metrics snapshot for an individual streaming session.
public struct StreamSessionRecord: Identifiable, Sendable, Equatable {
    public let id: StreamSessionID
    public let manifest: StreamManifest
    public var activeTransports: [NetworkTransportType]
    public var currentBitrateBps: Int
    public var roundTripTimeMs: Double
    public var packetLossPercent: Double
    public var droppedFrames: UInt64
    public var isProgramTally: Bool
    public var isPreviewTally: Bool

    public init(
        id: StreamSessionID,
        manifest: StreamManifest,
        activeTransports: [NetworkTransportType] = [],
        currentBitrateBps: Int = 6_000_000,
        roundTripTimeMs: Double = 0.0,
        packetLossPercent: Double = 0.0,
        droppedFrames: UInt64 = 0,
        isProgramTally: Bool = false,
        isPreviewTally: Bool = false
    ) {
        self.id = id
        self.manifest = manifest
        self.activeTransports = activeTransports
        self.currentBitrateBps = currentBitrateBps
        self.roundTripTimeMs = roundTripTimeMs
        self.packetLossPercent = packetLossPercent
        self.droppedFrames = droppedFrames
        self.isProgramTally = isProgramTally
        self.isPreviewTally = isPreviewTally
    }
}

/// Immutable state snapshot of the entire StreamRouter engine.
public struct StreamRouterSnapshot: Sendable, Equatable {
    public let isRunning: Bool
    public let sessions: [StreamSessionRecord]
    public let totalOutboundMbps: Double
    public let timestamp: Date

    public init(
        isRunning: Bool,
        sessions: [StreamSessionRecord],
        totalOutboundMbps: Double = 0.0,
        timestamp: Date = Date()
    ) {
        self.isRunning = isRunning
        self.sessions = sessions
        self.totalOutboundMbps = totalOutboundMbps
        self.timestamp = timestamp
    }
}

/// Public actor contract for the StreamRouter broadcast engine.
public protocol StreamRouterEngineProtocol: Actor {
    var isRunning: Bool { get }
    var currentSnapshot: StreamRouterSnapshot { get }

    func start() async throws
    func stop() async throws
    func dispatch(_ command: StreamRouterCommand) async throws
    func events() -> AsyncStream<StreamRouterEvent>
}
