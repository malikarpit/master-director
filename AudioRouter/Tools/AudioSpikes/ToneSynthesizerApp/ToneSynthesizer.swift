import AVFoundation
import Foundation

@main
struct ToneSynthesizer {
    static func main() {
        let args = CommandLine.arguments
        var freq: Double = 440.0
        var durationSeconds: Double = 60.0

        var i = 1
        while i < args.count {
            if args[i] == "--freq", i + 1 < args.count {
                freq = Double(args[i + 1]) ?? freq
                i += 1
            } else if args[i] == "--seconds", i + 1 < args.count {
                durationSeconds = Double(args[i + 1]) ?? durationSeconds
                i += 1
            }
            i += 1
        }

        if let bundleID = Bundle.main.bundleIdentifier {
            if bundleID.contains("880") {
                freq = 880.0
            } else if bundleID.contains("440") {
                freq = 440.0
            }
        }

        let engine = AVAudioEngine()
        let mixer = engine.mainMixerNode
        let sampleRate = mixer.outputFormat(forBus: 0).sampleRate > 0 ? mixer.outputFormat(forBus: 0).sampleRate : 44100.0

        var phase: Double = 0.0
        let phaseInc = (2.0 * .pi * freq) / sampleRate

        let src = AVAudioSourceNode { _, _, frameCount, abl in
            let ablPointer = UnsafeMutableAudioBufferListPointer(abl)
            for frame in 0..<Int(frameCount) {
                let val = Float(sin(phase) * 0.5)
                phase += phaseInc
                if phase > 2.0 * .pi { phase -= 2.0 * .pi }
                for buffer in ablPointer {
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = val
                }
            }
            return noErr
        }

        engine.attach(src)
        engine.connect(src, to: mixer, format: nil)

        do {
            try engine.start()
            let runUntil = Date(timeIntervalSinceNow: durationSeconds)
            while Date() < runUntil {
                RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.2))
            }
            engine.stop()
        } catch {
            fputs("Error starting engine: \(error)\n", stderr)
            exit(1)
        }
    }
}
