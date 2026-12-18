import Foundation
import StreamRouterCore

/// Sub-1.5ms Lip-Sync Phase Lock Engine coordinating audio and video streams with UnifiedMasterClock.
public final class LipSyncPhaseLockEngine: @unchecked Sendable {
    public enum PhaseLockState: String, Sendable {
        case phaseLocked = "Phase Locked (<1.5ms)"
        case slewing = "Micro-Slewing (Active)"
        case resyncing = "Resyncing (Hard Boundary)"
    }

    public struct Evaluation: Sendable {
        public let skewSeconds: Double
        public let state: PhaseLockState
        public let slewFactor: Double
    }

    public var onStateChanged: ((PhaseLockState) -> Void)?

    private let masterClock: UnifiedMasterClock
    private let lock = NSLock()
    private var lastVideoPTS: Double = 0.0
    private var lastAudioPTS: Double = 0.0
    private var currentState: PhaseLockState = .phaseLocked

    public init(masterClock: UnifiedMasterClock) {
        self.masterClock = masterClock
    }

    /// Feeds latest Video Presentation Timestamp.
    public func updateVideoPTS(_ pts: Double) -> Evaluation {
        lock.lock()
        lastVideoPTS = pts
        lock.unlock()
        return evaluate()
    }

    /// Feeds latest Audio Presentation Timestamp.
    public func updateAudioPTS(_ pts: Double) -> Evaluation {
        lock.lock()
        lastAudioPTS = pts
        lock.unlock()
        return evaluate()
    }

    private func evaluate() -> Evaluation {
        lock.lock()
        let vPTS = lastVideoPTS
        let aPTS = lastAudioPTS
        let oldState = currentState
        lock.unlock()

        guard vPTS > 0, aPTS > 0 else {
            return Evaluation(skewSeconds: 0, state: .phaseLocked, slewFactor: 1.0)
        }

        // Skew = Video PTS - Audio PTS
        let skew = vPTS - aPTS
        let absSkew = abs(skew)

        let newState: PhaseLockState
        if absSkew <= 0.0015 {
            newState = .phaseLocked
        } else if absSkew <= 0.015 {
            newState = .slewing
        } else {
            newState = .resyncing
        }

        let clockStatus = masterClock.updateDriftOffset(skewSeconds: skew)

        lock.lock()
        currentState = newState
        lock.unlock()

        if oldState != newState {
            onStateChanged?(newState)
        }

        return Evaluation(skewSeconds: skew, state: newState, slewFactor: clockStatus.currentSlewFactor)
    }

    public var state: PhaseLockState {
        lock.lock()
        defer { lock.unlock() }
        return currentState
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        lastVideoPTS = 0.0
        lastAudioPTS = 0.0
        currentState = .phaseLocked
        masterClock.reset()
    }
}
