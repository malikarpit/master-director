import Foundation

/// Real-time audio metering telemetry snapshot across sources, routes, and destinations.
public struct MeterSnapshot: Sendable {
    public let timestamp: UInt64
    public let sourceMeters: [SourceID: MeterValue]
    public let routeMeters: [RouteID: MeterValue]
    public let destinationMeters: [DestinationID: MeterValue]

    public init(
        timestamp: UInt64 = DispatchTime.now().uptimeNanoseconds,
        sourceMeters: [SourceID: MeterValue] = [:],
        routeMeters: [RouteID: MeterValue] = [:],
        destinationMeters: [DestinationID: MeterValue] = [:]
    ) {
        self.timestamp = timestamp
        self.sourceMeters = sourceMeters
        self.routeMeters = routeMeters
        self.destinationMeters = destinationMeters
    }
}

/// Instantaneous meter readings for an audio stream.
public struct MeterValue: Sendable {
    public let peakLinear: Float
    public let rmsLinear: Float
    public let callbackCount: Int64
    public let framesProcessed: Int64
    public let timestamp: UInt64
    public let isClipping: Bool
    public let clippedSampleCount: Int64

    public init(
        peakLinear: Float,
        rmsLinear: Float = 0.0,
        callbackCount: Int64 = 0,
        framesProcessed: Int64 = 0,
        timestamp: UInt64 = DispatchTime.now().uptimeNanoseconds,
        isClipping: Bool = false,
        clippedSampleCount: Int64 = 0
    ) {
        self.peakLinear = peakLinear
        self.rmsLinear = rmsLinear
        self.callbackCount = callbackCount
        self.framesProcessed = framesProcessed
        self.timestamp = timestamp
        self.isClipping = isClipping
        self.clippedSampleCount = clippedSampleCount
    }
}
