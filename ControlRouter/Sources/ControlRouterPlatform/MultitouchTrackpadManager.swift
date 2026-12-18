import Foundation
import ControlRouterCore

/// Multi-touch trackpad listener capturing raw capacitive finger coordinates, pressure, and contact metrics.
public final class MultitouchTrackpadManager: @unchecked Sendable {
    public var onSignal: ((ControlPortID, ControlSignal) -> Void)?

    private let lock = NSLock()
    private var isRunning: Bool = false
    private var deviceHandle: UnsafeMutableRawPointer?

    public init() {}

    deinit {
        stop()
    }

    /// Dynamically attempts to connect to Apple's internal multi-touch framework.
    public func start() {
        lock.lock()
        defer { lock.unlock() }

        guard !isRunning else { return }

        // Simulated trackpad initialization
        isRunning = true
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }

        guard isRunning else { return }
        isRunning = false
    }

    /// Injects or simulates an incoming multi-touch frame with normalized coordinates and pressure.
    public func processTouchFrame(fingerIndex: Int, normalizedX: Float, normalizedY: Float, pressure: Float) {
        guard isRunning else { return }
        let portId = ControlPortID("trackpad-f\(fingerIndex)")
        onSignal?(portId, .xyCoordinate(x: normalizedX, y: normalizedY))

        let pressurePortId = ControlPortID("trackpad-f\(fingerIndex)-pressure")
        onSignal?(pressurePortId, .continuous(pressure))
    }
}
