import Foundation
import Accelerate

/// A detected prominent spectral frequency peak.
public struct SpectralPeak: Hashable, Sendable, CustomStringConvertible {
    public let frequencyHz: Double
    public let magnitudeDb: Double

    public init(frequencyHz: Double, magnitudeDb: Double) {
        self.frequencyHz = frequencyHz
        self.magnitudeDb = magnitudeDb
    }

    public var description: String {
        String(format: "%.1f Hz (%.1f dBFS)", frequencyHz, magnitudeDb)
    }
}

/// Results of discrete Fourier spectral analysis on a captured PCM audio buffer.
public struct SpectralAnalysisResult: Sendable, CustomStringConvertible {
    public let sampleRate: Double
    public let fftSize: Int
    public let detectedPeaks: [SpectralPeak]
    public let dominantFrequencyHz: Double?

    public init(
        sampleRate: Double,
        fftSize: Int,
        detectedPeaks: [SpectralPeak],
        dominantFrequencyHz: Double?
    ) {
        self.sampleRate = sampleRate
        self.fftSize = fftSize
        self.detectedPeaks = detectedPeaks
        self.dominantFrequencyHz = dominantFrequencyHz
    }

    /// True if a spectral peak was identified within `toleranceHz` of the target frequency.
    public func hasPeak(near targetFrequencyHz: Double, toleranceHz: Double = 15.0, minDb: Double = -35.0) -> Bool {
        detectedPeaks.contains { peak in
            abs(peak.frequencyHz - targetFrequencyHz) <= toleranceHz && peak.magnitudeDb >= minDb
        }
    }

    public var description: String {
        if detectedPeaks.isEmpty {
            return "No prominent peaks detected (signal below -45 dBFS floor)"
        }
        return detectedPeaks.map(\.description).joined(separator: " | ")
    }
}

/// Real-time capable spectral analyzer using Apple Accelerate framework vDSP FFT.
public final class SpectralAnalyzer: Sendable {
    public init() {}

    /// Performs discrete Fourier analysis on PCM float samples and extracts prominent peaks.
    public static func analyze(
        samples: [Float],
        sampleRate: Double = 44100.0,
        fftSize: Int = 4096,
        peakThresholdDb: Double = -30.0
    ) -> SpectralAnalysisResult {
        guard samples.count >= fftSize, fftSize > 0, (fftSize & (fftSize - 1)) == 0 else {
            return SpectralAnalysisResult(
                sampleRate: sampleRate,
                fftSize: fftSize,
                detectedPeaks: [],
                dominantFrequencyHz: nil
            )
        }

        let halfN = fftSize / 2
        let log2n = vDSP_Length(log2(Double(fftSize)))
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return SpectralAnalysisResult(sampleRate: sampleRate, fftSize: fftSize, detectedPeaks: [], dominantFrequencyHz: nil)
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var windowed = [Float](samples.prefix(fftSize))

        // Apply Hann window to eliminate spectral leakage
        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        vDSP_vmul(windowed, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))

        var realPart = [Float](repeating: 0, count: halfN)
        var imagPart = [Float](repeating: 0, count: halfN)
        var magnitudes = [Float](repeating: 0, count: halfN)

        windowed.withUnsafeBufferPointer { inPtr in
            inPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { complexPtr in
                realPart.withUnsafeMutableBufferPointer { rPtr in
                    imagPart.withUnsafeMutableBufferPointer { iPtr in
                        var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                        vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(halfN))
                        vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                        magnitudes.withUnsafeMutableBufferPointer { mPtr in
                            vDSP_zvmags(&split, 1, mPtr.baseAddress!, 1, vDSP_Length(halfN))
                        }
                    }
                }
            }
        }

        var maxVal: Float = 0
        vDSP_maxv(magnitudes, 1, &maxVal, vDSP_Length(halfN))

        guard maxVal > 1e-12 else {
            return SpectralAnalysisResult(sampleRate: sampleRate, fftSize: fftSize, detectedPeaks: [], dominantFrequencyHz: nil)
        }

        var dbMagnitudes = [Float](repeating: 0, count: halfN)
        for i in 0..<halfN {
            let norm = max(1e-12, magnitudes[i] / maxVal)
            dbMagnitudes[i] = 10.0 * log10(norm)
        }

        // Peak detection with parabolic interpolation for sub-bin frequency accuracy
        var peaks: [SpectralPeak] = []
        let binWidth = sampleRate / Double(fftSize)

        for i in 2..<(halfN - 2) {
            let prev = dbMagnitudes[i - 1]
            let curr = dbMagnitudes[i]
            let next = dbMagnitudes[i + 1]

            if curr > prev && curr > next && curr >= Float(peakThresholdDb) {
                let alpha = Double(prev)
                let beta = Double(curr)
                let gamma = Double(next)
                let denom = alpha - 2.0 * beta + gamma
                let delta = denom != 0 ? 0.5 * (alpha - gamma) / denom : 0.0

                let freq = (Double(i) + delta) * binWidth
                peaks.append(SpectralPeak(frequencyHz: freq, magnitudeDb: Double(curr)))
            }
        }

        peaks.sort { $0.magnitudeDb > $1.magnitudeDb }

        return SpectralAnalysisResult(
            sampleRate: sampleRate,
            fftSize: fftSize,
            detectedPeaks: peaks,
            dominantFrequencyHz: peaks.first?.frequencyHz
        )
    }
}
