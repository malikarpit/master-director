import Foundation

/// Real-time metering snapshot for an active route.
public struct MeterReading: Sendable {
    public let peakLinear: Float       // 0.0–1.0+
    public let rmsLinear: Float
    public let callbackCount: UInt64
    public let framesProcessed: UInt64
    public let isClipping: Bool
    public let clippedSampleCount: UInt64

    public init(
        peakLinear: Float = 0,
        rmsLinear: Float = 0,
        callbackCount: UInt64 = 0,
        framesProcessed: UInt64 = 0,
        isClipping: Bool = false,
        clippedSampleCount: UInt64 = 0
    ) {
        self.peakLinear = peakLinear
        self.rmsLinear = rmsLinear
        self.callbackCount = callbackCount
        self.framesProcessed = framesProcessed
        self.isClipping = isClipping
        self.clippedSampleCount = clippedSampleCount
    }
}

/// Abstracts a single active route's execution lifecycle.
public protocol RouteExecuting: Sendable {
    var routeID: RouteID { get }
    var state: RouteActualState { get async }
    func start() async throws
    func stop() async throws
    func observeMetering() async -> AsyncStream<MeterReading>
    func updateConfiguration(_ config: RouteConfiguration) throws
    func currentMeterReading() -> MeterReading
}

public extension RouteExecuting {
    func updateConfiguration(_ config: RouteConfiguration) throws {}
    func currentMeterReading() -> MeterReading { MeterReading() }
}
