import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform

/// Discovered capabilities of the host testing machine
public struct HostAudioCapabilities: Sendable {
    public let transports: Set<TransportType>
    public let sampleRates: Set<Double>
    public let supports3_5mmHeadphone: Bool
    public let supports192kHz: Bool
    public let supportsMultiChannel: Bool // > 2 channels
    public let supportsBluetoothSBC_AAC: Bool
    public let supportsAirPodsEcosystem: Bool
}

/// Evaluation verdict for capability-aware hardware tests
public enum CapabilityEvaluation: Sendable, Equatable {
    case supported
    case unsupported(reason: String)
}

/// Adapter responsible for enumerating host audio hardware and evaluating scenario capabilities
public final class HardwareAdapter: @unchecked Sendable {

    public static let shared = HardwareAdapter()

    public init() {}

    /// Query the current host machine for audio capabilities
    public func discoverHostCapabilities() -> HostAudioCapabilities {
        var transports: Set<TransportType> = [.builtIn]
        let sampleRates: Set<Double> = [44100.0, 48000.0]
        let supports3_5mm = true
        var supports192k = false
        let supportsMultiCh = false
        var supportsBT = false
        var supportsAirPods = false

        // Query system_profiler SPAudioDataType or HAL
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPAudioDataType"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if let output = String(data: data, encoding: .utf8) {
                if output.contains("Transport: Bluetooth") || output.contains("Bluetooth") {
                    transports.insert(.bluetooth)
                    supportsBT = true
                }
                if output.contains("AirPods") {
                    transports.insert(.bluetooth)
                    supportsAirPods = true
                }
                if output.contains("Transport: USB") || output.contains("USB Audio") {
                    transports.insert(.usb)
                }
                if output.contains("DisplayPort") {
                    transports.insert(.displayPort)
                }
                if output.contains("HDMI") {
                    transports.insert(.hdmi)
                }
                if output.contains("192000") {
                    supports192k = true
                }
            }
        } catch {
            // Fallback to baseline
        }

        return HostAudioCapabilities(
            transports: transports,
            sampleRates: sampleRates,
            supports3_5mmHeadphone: supports3_5mm,
            supports192kHz: supports192k,
            supportsMultiChannel: supportsMultiCh,
            supportsBluetoothSBC_AAC: supportsBT,
            supportsAirPodsEcosystem: supportsAirPods
        )
    }

    /// Evaluate if a target test capability is physically present on this test machine
    public func evaluate(transport: TransportType) -> CapabilityEvaluation {
        let caps = discoverHostCapabilities()
        if caps.transports.contains(transport) {
            return .supported
        } else {
            return .unsupported(reason: "Transport '\(transport.rawValue)' is not physically connected to this test host.")
        }
    }

    public func evaluate(sampleRate: Double) -> CapabilityEvaluation {
        let caps = discoverHostCapabilities()
        if caps.sampleRates.contains(sampleRate) {
            return .supported
        } else {
            return .unsupported(reason: "Sample rate \(sampleRate) Hz is not supported by discovered physical hardware.")
        }
    }

    /// Creates a high-fidelity mock DeviceRecord for deterministic testing of unexposed topologies
    public func createMockDevice(
        uid: String,
        name: String,
        transport: TransportType,
        sampleRate: Double = 48000.0,
        channels: Int = 2,
        direction: DeviceDirection = .output
    ) -> DeviceRecord {
        DeviceRecord(
            uid: DeviceUID(uid),
            objectID: PlatformObjectHandle(abs(uid.hashValue % 10000) + 500),
            name: name,
            manufacturer: "AudioRouter Mock",
            transportType: transport,
            direction: direction,
            nominalSampleRate: sampleRate,
            availableSampleRates: [SampleRateRange(minimum: 44100.0, maximum: sampleRate)],
            inputChannelCount: direction == .input ? channels : 0,
            outputChannelCount: direction == .output ? channels : 0,
            bufferFrameSize: 512,
            bufferFrameRange: 64...2048,
            latency: 128,
            safetyOffset: 32,
            clockDomain: 0,
            isAlive: true,
            isRunning: true
        )
    }
}
