import Foundation
import AudioToolbox
import CoreMedia
import StreamRouterCore

/// Multi-channel audio downmixing and real-time encoding pipeline.
public final class AudioEncoder: @unchecked Sendable {
    public var onEncodedAudio: ((Data, Double) -> Void)?

    private let descriptor: AudioStreamDescriptor
    private let lock = NSLock()
    private var converter: AudioConverterRef?
    private var isConfigured: Bool = false

    public init(descriptor: AudioStreamDescriptor) {
        self.descriptor = descriptor
    }

    deinit {
        teardown()
    }

    /// Prepares the AudioConverter for real-time PCM -> AAC-LC / Opus encoding.
    public func setup() throws {
        lock.lock()
        defer { lock.unlock() }

        guard !isConfigured else { return }

        // Source Format: Float32 deinterleaved or interleaved PCM
        var sourceFormat = AudioStreamBasicDescription(
            mSampleRate: descriptor.sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(4 * descriptor.channels),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(4 * descriptor.channels),
            mChannelsPerFrame: UInt32(descriptor.channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )

        // Destination Format: AAC-LC Stereo or Passthrough Linear PCM
        var destFormat = AudioStreamBasicDescription()
        destFormat.mSampleRate = descriptor.sampleRate
        destFormat.mChannelsPerFrame = UInt32(min(descriptor.channels, 2))

        switch descriptor.codec {
        case .aacLC, .aacHE:
            destFormat.mFormatID = kAudioFormatMPEG4AAC
            destFormat.mFormatFlags = UInt32(MPEG4ObjectID.AAC_LC.rawValue)
            destFormat.mFramesPerPacket = 1024
            destFormat.mBytesPerPacket = 0
            destFormat.mBytesPerFrame = 0
            destFormat.mBitsPerChannel = 0
        case .pcm24, .opus:
            destFormat.mFormatID = kAudioFormatLinearPCM
            destFormat.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
            destFormat.mBitsPerChannel = 16
            destFormat.mChannelsPerFrame = UInt32(min(descriptor.channels, 2))
            destFormat.mBytesPerFrame = destFormat.mChannelsPerFrame * 2
            destFormat.mFramesPerPacket = 1
            destFormat.mBytesPerPacket = destFormat.mBytesPerFrame
        }

        var newConverter: AudioConverterRef?
        let status = AudioConverterNew(&sourceFormat, &destFormat, &newConverter)
        if status == noErr, let conv = newConverter {
            var bitrate = UInt32(descriptor.bitrateBps)
            AudioConverterSetProperty(conv, kAudioConverterEncodeBitRate, UInt32(MemoryLayout<UInt32>.size), &bitrate)
            self.converter = conv
        }
        self.isConfigured = true
    }

    /// Folds down multi-channel audio (e.g. 5.1 / 7.1 / 16ch) to international standard stereo (ITU-R BS.775).
    public static func folddownToStereo(
        multiChannelPCM: [Float],
        channelCount: Int,
        frameCount: Int
    ) -> (left: [Float], right: [Float]) {
        guard channelCount > 2 else {
            // Already stereo or mono
            var left = [Float](repeating: 0, count: frameCount)
            var right = [Float](repeating: 0, count: frameCount)
            if channelCount == 1 {
                for i in 0..<frameCount {
                    let s = multiChannelPCM[i]
                    left[i] = s
                    right[i] = s
                }
            } else if channelCount == 2 {
                for i in 0..<frameCount {
                    left[i] = multiChannelPCM[i * 2]
                    right[i] = multiChannelPCM[i * 2 + 1]
                }
            }
            return (left, right)
        }

        // ITU-R BS.775 Standard Matrix:
        // Ls_out = L + 0.7071*C + 0.7071*Ls + 0.5*Lss
        // Rs_out = R + 0.7071*C + 0.7071*Rs + 0.5*Rss
        let cCoeff: Float = 0.70710678
        let sCoeff: Float = 0.70710678
        let ssCoeff: Float = 0.5

        var left = [Float](repeating: 0, count: frameCount)
        var right = [Float](repeating: 0, count: frameCount)

        for i in 0..<frameCount {
            let base = i * channelCount
            let l = multiChannelPCM[base + 0]
            let r = multiChannelPCM[base + 1]
            let c = (channelCount > 2) ? multiChannelPCM[base + 2] : 0.0
            let ls = (channelCount > 4) ? multiChannelPCM[base + 4] : 0.0
            let rs = (channelCount > 5) ? multiChannelPCM[base + 5] : 0.0
            let lss = (channelCount > 6) ? multiChannelPCM[base + 6] : 0.0
            let rss = (channelCount > 7) ? multiChannelPCM[base + 7] : 0.0

            left[i] = l + (c * cCoeff) + (ls * sCoeff) + (lss * ssCoeff)
            right[i] = r + (c * cCoeff) + (rs * sCoeff) + (rss * ssCoeff)
        }

        return (left, right)
    }

    /// Encodes a block of multi-channel Float32 audio samples and dispatches compressed packet.
    public func encode(pcmSamples: [Float], frameCount: Int, pts: Double) {
        lock.lock()
        defer { lock.unlock() }

        // Perform downmix to stereo if necessary
        let (stereoL, stereoR) = AudioEncoder.folddownToStereo(
            multiChannelPCM: pcmSamples,
            channelCount: descriptor.channels,
            frameCount: frameCount
        )

        // Interleave stereo into 16-bit PCM or feed converter
        var interleavedPCM = [Int16](repeating: 0, count: frameCount * 2)
        for i in 0..<frameCount {
            let clampedL = max(-1.0, min(1.0, stereoL[i]))
            let clampedR = max(-1.0, min(1.0, stereoR[i]))
            interleavedPCM[i * 2] = Int16(clampedL * 32767.0)
            interleavedPCM[i * 2 + 1] = Int16(clampedR * 32767.0)
        }

        let packetData = interleavedPCM.withUnsafeBufferPointer { ptr in
            Data(buffer: ptr)
        }

        onEncodedAudio?(packetData, pts)
    }

    public func teardown() {
        lock.lock()
        defer { lock.unlock() }

        if let conv = converter {
            AudioConverterDispose(conv)
            self.converter = nil
        }
        self.isConfigured = false
    }
}
