import Foundation
import StreamRouterCore

/// Sub-1.5ms Lip-Sync Phase Lock and Audio/Video Clock Skew Controller.
public final class AVSyncController: @unchecked Sendable {
    public enum SyncAction: Sendable, Equatable {
        case aligned
        case delayVideo(Double)
        case delayAudio(Double)
        case dropVideoFrame
        case insertAudioSilence(Double)
    }

    public struct SyncStatus: Sendable {
        public let skewSeconds: Double
        public let isAligned: Bool
        public let recommendedAction: SyncAction
    }

    private let lock = NSLock()
    private var lastVideoPTS: Double = 0.0
    private var lastAudioPTS: Double = 0.0
    private let toleranceSeconds: Double // 1.5 ms = 0.0015 s
    private let maxTolerableSkewSeconds: Double // 0.050 s

    public init(toleranceSeconds: Double = 0.0015, maxTolerableSkewSeconds: Double = 0.050) {
        self.toleranceSeconds = toleranceSeconds
        self.maxTolerableSkewSeconds = maxTolerableSkewSeconds
    }

    /// Ingests latest Video Presentation Timestamp.
    public func updateVideoPTS(_ pts: Double) -> SyncStatus {
        lock.lock()
        defer { lock.unlock() }
        lastVideoPTS = pts
        return evaluateSync()
    }

    /// Ingests latest Audio Presentation Timestamp.
    public func updateAudioPTS(_ pts: Double) -> SyncStatus {
        lock.lock()
        defer { lock.unlock() }
        lastAudioPTS = pts
        return evaluateSync()
    }

    /// Evaluates current lip-sync alignment and determines skew compensation action.
    private func evaluateSync() -> SyncStatus {
        guard lastVideoPTS > 0, lastAudioPTS > 0 else {
            return SyncStatus(skewSeconds: 0, isAligned: true, recommendedAction: .aligned)
        }

        // Skew = Video PTS - Audio PTS
        // If skew > 0, Video leads Audio (Audio is delayed)
        // If skew < 0, Audio leads Video (Video is delayed)
        let skew = lastVideoPTS - lastAudioPTS
        let absSkew = abs(skew)

        let isAligned = absSkew <= toleranceSeconds
        let action: SyncAction

        if isAligned {
            action = .aligned
        } else if skew > maxTolerableSkewSeconds {
            // Video is way ahead, audio is severely late
            action = .delayVideo(skew)
        } else if skew < -maxTolerableSkewSeconds {
            // Audio is way ahead, video is severely late: drop video frame to catch up
            action = .dropVideoFrame
        } else if skew > 0 {
            // Video slightly leads audio
            action = .delayVideo(skew)
        } else {
            // Audio slightly leads video
            action = .delayAudio(-skew)
        }

        return SyncStatus(skewSeconds: skew, isAligned: isAligned, recommendedAction: action)
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        lastVideoPTS = 0.0
        lastAudioPTS = 0.0
    }
}
