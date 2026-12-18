import Testing
import Foundation
@testable import AudioRouterDiagnostics

@Suite("Spectral Analyzer & Signal Mixing Tests")
struct SpectralAnalyzerTests {
    let sampleRate: Double = 44100.0
    let fftSize: Int = 4096

    func generateSine(frequency: Double, durationFrames: Int = 4096) -> [Float] {
        var samples = [Float](repeating: 0, count: durationFrames)
        for i in 0..<durationFrames {
            samples[i] = Float(sin(2.0 * .pi * frequency * Double(i) / sampleRate) * 0.5)
        }
        return samples
    }

    @Test("SpectralAnalyzer detects pure 440 Hz tone accurately")
    func test440HzDetection() {
        let tone440 = generateSine(frequency: 440.0)
        let result = SpectralAnalyzer.analyze(samples: tone440, sampleRate: sampleRate, fftSize: fftSize)

        #expect(result.detectedPeaks.count >= 1)
        #expect(result.hasPeak(near: 440.0, toleranceHz: 3.0) == true)
        if let dom = result.dominantFrequencyHz {
            #expect(abs(dom - 440.0) < 1.0)
        }
    }

    @Test("SpectralAnalyzer detects pure 880 Hz tone accurately")
    func test880HzDetection() {
        let tone880 = generateSine(frequency: 880.0)
        let result = SpectralAnalyzer.analyze(samples: tone880, sampleRate: sampleRate, fftSize: fftSize)

        #expect(result.detectedPeaks.count >= 1)
        #expect(result.hasPeak(near: 880.0, toleranceHz: 3.0) == true)
        if let dom = result.dominantFrequencyHz {
            #expect(abs(dom - 880.0) < 1.0)
        }
    }

    @Test("SpectralAnalyzer detects dual-source mixed 440 Hz + 880 Hz signal")
    func testDualSourceMixedSignal() {
        let tone440 = generateSine(frequency: 440.0)
        let tone880 = generateSine(frequency: 880.0)

        // Mixed sum signal: y[n] = x_A[n] + x_B[n]
        var mixed = [Float](repeating: 0, count: fftSize)
        for i in 0..<fftSize {
            mixed[i] = tone440[i] + tone880[i]
        }

        let result = SpectralAnalyzer.analyze(samples: mixed, sampleRate: sampleRate, fftSize: fftSize)

        #expect(result.hasPeak(near: 440.0, toleranceHz: 3.0) == true)
        #expect(result.hasPeak(near: 880.0, toleranceHz: 3.0) == true)
    }
}
