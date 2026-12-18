import Testing
import Foundation
@testable import AudioRouterAudio
@testable import AudioRouterCore

@Suite("Real-Time Safety & Atomics Tests")
struct RealTimeSafetyTests {
    @Test("AtomicAudioMeter records callbacks, frames, and monotonic peak accurately")
    func testAtomicAudioMeterBasic() {
        let meter = AtomicAudioMeter()
        #expect(meter.snapshot().callbackCount == 0)
        #expect(meter.snapshot().framesProcessed == 0)
        #expect(meter.snapshot().peakLinear == 0.0)

        meter.recordFrames(count: 512, peak: 0.25)
        var snap = meter.snapshot()
        #expect(snap.callbackCount == 1)
        #expect(snap.framesProcessed == 512)
        #expect(abs(snap.peakLinear - 0.25) < 0.0001)

        // Lower peak does not downgrade peakLinear
        meter.recordFrames(count: 256, peak: 0.10)
        snap = meter.snapshot()
        #expect(snap.callbackCount == 2)
        #expect(snap.framesProcessed == 768)
        #expect(abs(snap.peakLinear - 0.25) < 0.0001)

        // Higher peak upgrades peakLinear
        meter.recordFrames(count: 512, peak: 0.85)
        snap = meter.snapshot()
        #expect(snap.callbackCount == 3)
        #expect(snap.framesProcessed == 1280)
        #expect(abs(snap.peakLinear - 0.85) < 0.0001)

        // Reset clears all counters
        meter.reset()
        snap = meter.snapshot()
        #expect(snap.callbackCount == 0)
        #expect(snap.framesProcessed == 0)
        #expect(snap.peakLinear == 0.0)

        let samples: [Float] = [1.0, 0.0, -1.0, 0.0]
        samples.withUnsafeBufferPointer { buffer in
            meter.recordFrames(count: 4, peak: 1.0, samples: buffer.baseAddress)
        }
        #expect(abs(meter.snapshot().rmsLinear - 0.70710677) < 0.0001)

        let largeMeter = AtomicAudioMeter()
        let largeSamples = Array(repeating: Float(0.5), count: 5000)
        largeSamples.withUnsafeBufferPointer { buffer in
            largeMeter.recordFrames(count: UInt32(largeSamples.count), peak: 0.5, samples: buffer.baseAddress)
        }
        #expect(abs(largeMeter.snapshot().rmsLinear - 0.5) < 0.0001)
    }

    @Test("AtomicAudioMeter concurrent audio callback load test")
    func testAtomicAudioMeterConcurrent() async {
        let meter = AtomicAudioMeter()
        let iterationsPerThread = 1000
        let threadCount = 8

        await withTaskGroup(of: Void.self) { group in
            // Writer tasks (simulating real-time audio threads)
            for t in 0..<threadCount {
                group.addTask {
                    for i in 1...iterationsPerThread {
                        let peak = Float(t * iterationsPerThread + i) / Float(threadCount * iterationsPerThread)
                        meter.recordFrames(count: 128, peak: peak)
                    }
                }
            }
            // Reader tasks (simulating UI/metering polling)
            for _ in 0..<4 {
                group.addTask {
                    for _ in 0..<500 {
                        _ = meter.snapshot()
                    }
                }
            }
        }

        let finalSnapshot = meter.snapshot()
        let expectedTotalCallbacks = UInt64(threadCount * iterationsPerThread)
        let expectedTotalFrames = UInt64(threadCount * iterationsPerThread * 128)

        #expect(finalSnapshot.callbackCount == expectedTotalCallbacks)
        #expect(finalSnapshot.framesProcessed == expectedTotalFrames)
        #expect(abs(finalSnapshot.peakLinear - 1.0) < 0.001)
    }

    @Test("AtomicRouteParameters lock-free gain, mute, and pan behavior")
    func testAtomicRouteParameters() {
        let params = AtomicRouteParameters(gain: 0.8, isMuted: false, pan: -0.2)
        
        #expect(abs(params.effectiveVolume() - 0.8) < 0.001)
        #expect(abs(params.effectivePan() - (-0.2)) < 0.001)

        // Mute overrides effective volume to 0.0 without losing configured gain
        params.update(gain: 0.8, isMuted: true, pan: 0.5)
        #expect(params.effectiveVolume() == 0.0)
        #expect(abs(params.effectivePan() - 0.5) < 0.001)

        let current = params.current()
        #expect(abs(current.gain - 0.8) < 0.001)
        #expect(current.isMuted == true)

        // Unmuting restores configured gain
        params.update(gain: 0.8, isMuted: false, pan: 0.5)
        #expect(abs(params.effectiveVolume() - 0.8) < 0.001)

        // Out-of-bounds gain and pan are clamped safely
        params.update(gain: 1.5, isMuted: false, pan: 2.0)
        #expect(params.effectiveVolume() == 1.5)
        #expect(params.effectivePan() == 1.0)

        params.update(gain: 2.5, isMuted: false, pan: -2.0)
        #expect(params.effectiveVolume() == 2.0)

        params.update(gain: -0.5, isMuted: false, pan: -2.0)
        #expect(params.effectiveVolume() == 0.0)
        #expect(params.effectivePan() == -1.0)
    }

    @Test("AtomicRouteParameters concurrent modification and reading")
    func testAtomicRouteParametersConcurrent() async {
        let params = AtomicRouteParameters(gain: 0.5, isMuted: false, pan: 0.0)

        await withTaskGroup(of: Void.self) { group in
            // Rapid control plane updates
            group.addTask {
                for i in 0..<2000 {
                    let gain = Float(i % 100) / 100.0
                    let mute = (i % 2 == 0)
                    let pan = Float((i % 200) - 100) / 100.0
                    params.update(gain: gain, isMuted: mute, pan: pan)
                }
            }
            // Rapid audio thread parameter reads
            for _ in 0..<4 {
                group.addTask {
                    for _ in 0..<2000 {
                        let vol = params.effectiveVolume()
                        let pan = params.effectivePan()
                        #expect(vol >= 0.0 && vol <= 1.0)
                        #expect(pan >= -1.0 && pan <= 1.0)
                    }
                }
            }
        }
    }

    @Test("Enhanced driver kernel atomic DSP parameters: Limiter, Ducking, EQ, Tap")
    func testEnhancedDriverKernelParameters() {
        let params = AtomicRouteParameters(gain: 1.0, isMuted: false, pan: 0.0)

        // Verify initial state
        let initial = params.current()
        #expect(initial.isLimiterEnabled == true)
        #expect(initial.duckingGain == 1.0)
        #expect(initial.bassGainDB == 0.0)
        #expect(initial.trebleGainDB == 0.0)
        #expect(initial.isTapRecordingActive == false)
        #expect(params.effectiveVolume() == 1.0)

        // Test Ducking
        params.updateDucking(gain: 0.2)
        #expect(abs(params.current().duckingGain - 0.2) < 0.001)
        #expect(abs(params.effectiveVolume() - 0.2) < 0.001)

        // Test Limiter Toggle
        params.updateLimiter(enabled: false)
        #expect(params.current().isLimiterEnabled == false)

        // Test EQ update
        params.updateEQ(bassDB: 6.0, trebleDB: -3.5)
        let eqParams = params.current()
        #expect(abs(eqParams.bassGainDB - 6.0) < 0.001)
        #expect(abs(eqParams.trebleGainDB - (-3.5)) < 0.001)

        // Test Tap Recording Toggle
        params.updateTapRecording(active: true)
        #expect(params.current().isTapRecordingActive == true)
    }
}
