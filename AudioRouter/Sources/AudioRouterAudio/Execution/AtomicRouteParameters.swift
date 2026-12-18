import Foundation
import Atomics
import AudioRouterCore

/// Lock-free, wait-free container for edge route parameters (gain, mute, pan, limiter, ducking, EQ, tap recording)
/// built on modern Apple Swift Atomics.
/// Allows control threads to modify DSP parameters without stalling the real-time audio thread or triggering data races.
public final class AtomicRouteParameters: Sendable {
    private let _gainBits: ManagedAtomic<Int32>
    private let _isMutedBits: ManagedAtomic<Int32>
    private let _panBits: ManagedAtomic<Int32>
    private let _limiterEnabledBits: ManagedAtomic<Int32>
    private let _duckingGainBits: ManagedAtomic<Int32>
    private let _bassGainDBBits: ManagedAtomic<Int32>
    private let _trebleGainDBBits: ManagedAtomic<Int32>
    private let _tapRecordingActiveBits: ManagedAtomic<Int32>

    public init(
        gain: Float = 1.0,
        isMuted: Bool = false,
        pan: Float = 0.0,
        isLimiterEnabled: Bool = true,
        duckingGain: Float = 1.0,
        bassGainDB: Float = 0.0,
        trebleGainDB: Float = 0.0,
        isTapRecordingActive: Bool = false
    ) {
        self._gainBits = ManagedAtomic<Int32>(Int32(bitPattern: gain.bitPattern))
        self._isMutedBits = ManagedAtomic<Int32>(isMuted ? 1 : 0)
        self._panBits = ManagedAtomic<Int32>(Int32(bitPattern: pan.bitPattern))
        self._limiterEnabledBits = ManagedAtomic<Int32>(isLimiterEnabled ? 1 : 0)
        self._duckingGainBits = ManagedAtomic<Int32>(Int32(bitPattern: duckingGain.bitPattern))
        self._bassGainDBBits = ManagedAtomic<Int32>(Int32(bitPattern: bassGainDB.bitPattern))
        self._trebleGainDBBits = ManagedAtomic<Int32>(Int32(bitPattern: trebleGainDB.bitPattern))
        self._tapRecordingActiveBits = ManagedAtomic<Int32>(isTapRecordingActive ? 1 : 0)
    }

    /// Read parameters on the real-time audio thread (wait-free, zero locks, synchronized acquiring loads).
    @inline(__always)
    public func current() -> (
        gain: Float,
        isMuted: Bool,
        pan: Float,
        isLimiterEnabled: Bool,
        duckingGain: Float,
        bassGainDB: Float,
        trebleGainDB: Float,
        isTapRecordingActive: Bool
    ) {
        let gain = Float(bitPattern: UInt32(bitPattern: _gainBits.load(ordering: .acquiring)))
        let isMuted = _isMutedBits.load(ordering: .acquiring) != 0
        let pan = Float(bitPattern: UInt32(bitPattern: _panBits.load(ordering: .acquiring)))
        let isLimiterEnabled = _limiterEnabledBits.load(ordering: .acquiring) != 0
        let duckingGain = Float(bitPattern: UInt32(bitPattern: _duckingGainBits.load(ordering: .acquiring)))
        let bassGainDB = Float(bitPattern: UInt32(bitPattern: _bassGainDBBits.load(ordering: .acquiring)))
        let trebleGainDB = Float(bitPattern: UInt32(bitPattern: _trebleGainDBBits.load(ordering: .acquiring)))
        let isTapRecordingActive = _tapRecordingActiveBits.load(ordering: .acquiring) != 0

        return (
            gain: gain,
            isMuted: isMuted,
            pan: pan,
            isLimiterEnabled: isLimiterEnabled,
            duckingGain: duckingGain,
            bassGainDB: bassGainDB,
            trebleGainDB: trebleGainDB,
            isTapRecordingActive: isTapRecordingActive
        )
    }

    /// Effective linear volume accounting for mute status and ducking (0.0 if muted).
    @inline(__always)
    public func effectiveVolume() -> Float {
        if _isMutedBits.load(ordering: .acquiring) != 0 { return 0.0 }
        let rawGain = Float(bitPattern: UInt32(bitPattern: _gainBits.load(ordering: .acquiring)))
        let ducking = Float(bitPattern: UInt32(bitPattern: _duckingGainBits.load(ordering: .acquiring)))
        return max(0.0, min(2.0, rawGain)) * max(0.0, min(1.0, ducking))
    }

    /// Effective pan clamped between -1.0 and 1.0.
    @inline(__always)
    public func effectivePan() -> Float {
        let rawPan = Float(bitPattern: UInt32(bitPattern: _panBits.load(ordering: .acquiring)))
        return max(-1.0, min(1.0, rawPan))
    }

    /// Update core volume/mute/pan parameters from the control thread (wait-free, releasing atomic stores).
    public func update(gain: Float, isMuted: Bool, pan: Float) {
        let newGainBits = Int32(bitPattern: gain.bitPattern)
        _gainBits.store(newGainBits, ordering: .releasing)

        let desired: Int32 = isMuted ? 1 : 0
        _isMutedBits.store(desired, ordering: .releasing)

        let newPanBits = Int32(bitPattern: pan.bitPattern)
        _panBits.store(newPanBits, ordering: .releasing)
    }

    /// Enable or disable the real-time anti-clipping brickwall limiter.
    public func updateLimiter(enabled: Bool) {
        _limiterEnabledBits.store(enabled ? 1 : 0, ordering: .releasing)
    }

    /// Update auto-ducking attenuation (1.0 = full volume, 0.2 = ducked by 14 dB).
    public func updateDucking(gain: Float) {
        let clamped = max(0.0, min(1.0, gain))
        _duckingGainBits.store(Int32(bitPattern: clamped.bitPattern), ordering: .releasing)
    }

    /// Update equalizer shelf gain in dB (e.g. -12.0 dB to +12.0 dB).
    public func updateEQ(bassDB: Float, trebleDB: Float) {
        _bassGainDBBits.store(Int32(bitPattern: bassDB.bitPattern), ordering: .releasing)
        _trebleGainDBBits.store(Int32(bitPattern: trebleDB.bitPattern), ordering: .releasing)
    }

    /// Toggle downstream tap recording or loopback forwarding.
    public func updateTapRecording(active: Bool) {
        _tapRecordingActiveBits.store(active ? 1 : 0, ordering: .releasing)
    }
}
