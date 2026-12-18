import CoreAudio
import Foundation

// MARK: - Helpers

enum AudioObjectPropertyError: Error {
    case unableToGetPropertyDataSize(OSStatus)
    case unableToGetPropertyData(OSStatus)
}

func fourCC(_ value: UInt32) -> String {
    let bytes: [UInt8] = [
        UInt8((value >> 24) & 0xFF),
        UInt8((value >> 16) & 0xFF),
        UInt8((value >> 8) & 0xFF),
        UInt8(value & 0xFF)
    ]
    let string = String(bytes.compactMap {
        ($0 >= 32 && $0 <= 126) ? Character(UnicodeScalar($0)) : nil
    })
    if string.count == 4 {
        return string
    }
    return "0x" + String(format: "%08X", value)
}

func getPropertyData<T>(
    objectID: AudioObjectID,
    selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
    element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
) throws -> T {
    var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: scope,
        mElement: element
    )
    var dataSize = UInt32(MemoryLayout<T>.size)
    return try withUnsafeTemporaryAllocation(of: T.self, capacity: 1) { buffer in
        let status = AudioObjectGetPropertyData(
            objectID,
            &address,
            0,
            nil,
            &dataSize,
            buffer.baseAddress!
        )
        guard status == noErr else {
            throw AudioObjectPropertyError.unableToGetPropertyData(status)
        }
        return buffer.baseAddress!.pointee
    }
}

func getPropertyDataOptional<T>(
    objectID: AudioObjectID,
    selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
    element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
) -> T? {
    try? getPropertyData(objectID: objectID, selector: selector, scope: scope, element: element)
}

func getString(
    objectID: AudioObjectID,
    selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
    element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
) -> String? {
    var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: scope,
        mElement: element
    )
    var dataSize = UInt32(MemoryLayout<CFString?>.size)
    var unmanagedStr: Unmanaged<CFString>? = nil
    let status = AudioObjectGetPropertyData(
        objectID,
        &address,
        0,
        nil,
        &dataSize,
        &unmanagedStr
    )
    if status == noErr, let unmanaged = unmanagedStr {
        return unmanaged.takeRetainedValue() as String
    }
    return nil
}

// MARK: - Core Audio Device & Stream Querying

struct StreamInfo {
    let streamID: AudioStreamID
    let direction: String
    let terminalType: String
    let virtualFormat: AudioStreamBasicDescription?
    let physicalFormat: AudioStreamBasicDescription?
    let streamLatency: UInt32?
    let availableVirtualFormats: [AudioStreamRangedDescription]
}

struct ExtendedDeviceInfo {
    let objectID: AudioObjectID
    let name: String
    let manufacturer: String?
    let uid: String?
    let modelUID: String?
    let transportType: String?
    let isAlive: Bool
    let isRunning: Bool
    let isDefaultInput: Bool
    let isDefaultOutput: Bool
    let clockDomain: UInt32?
    let currentNominalSampleRate: Double?
    let availableSampleRates: [Double]
    let sampleRateRanges: [AudioValueRange]
    let inputChannels: Int
    let outputChannels: Int
    let currentBufferFrameSize: UInt32?
    let bufferFrameSizeRange: AudioValueRange?
    let inputLatency: UInt32?
    let outputLatency: UInt32?
    let inputSafetyOffset: UInt32?
    let outputSafetyOffset: UInt32?
    let inputStreams: [StreamInfo]
    let outputStreams: [StreamInfo]
}

func getDeviceIDs() -> [AudioObjectID] {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var dataSize: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize) == noErr, dataSize > 0 else {
        return []
    }
    let count = Int(dataSize) / MemoryLayout<AudioObjectID>.stride
    var devices = Array(repeating: AudioObjectID(0), count: count)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &devices) == noErr else {
        return []
    }
    return devices
}

func getChannelCount(deviceID: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyStreamConfiguration,
        mScope: scope,
        mElement: kAudioObjectPropertyElementMain
    )
    var dataSize: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr, dataSize > 0 else {
        return 0
    }
    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(dataSize), alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { raw.deallocate() }
    guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, raw) == noErr else {
        return 0
    }
    let bufferList = raw.assumingMemoryBound(to: AudioBufferList.self)
    let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
    return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
}

func getTransportType(deviceID: AudioObjectID) -> String? {
    guard let transport: UInt32 = getPropertyDataOptional(objectID: deviceID, selector: kAudioDevicePropertyTransportType) else {
        return nil
    }
    let name: String
    switch transport {
    case kAudioDeviceTransportTypeBuiltIn: name = "Built-in"
    case kAudioDeviceTransportTypeBluetooth: name = "Bluetooth"
    case kAudioDeviceTransportTypeBluetoothLE: name = "Bluetooth LE"
    case kAudioDeviceTransportTypeUSB: name = "USB"
    case kAudioDeviceTransportTypeHDMI: name = "HDMI"
    case kAudioDeviceTransportTypeDisplayPort: name = "DisplayPort"
    case kAudioDeviceTransportTypePCI: name = "PCI"
    case kAudioDeviceTransportTypeVirtual: name = "Virtual"
    case kAudioDeviceTransportTypeAggregate: name = "Aggregate"
    case kAudioDeviceTransportTypeAVB: name = "AVB"
    default: name = "Unknown"
    }
    return "\(name) (\(fourCC(transport)))"
}

func getSampleRateInfo(deviceID: AudioObjectID) -> (discrete: [Double], ranges: [AudioValueRange]) {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var dataSize: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr, dataSize > 0 else {
        return ([], [])
    }
    let count = Int(dataSize) / MemoryLayout<AudioValueRange>.stride
    var ranges = Array(repeating: AudioValueRange(mMinimum: 0, mMaximum: 0), count: count)
    guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &ranges) == noErr else {
        return ([], [])
    }
    var discrete: [Double] = []
    for r in ranges {
        if r.mMinimum == r.mMaximum {
            discrete.append(r.mMinimum)
        } else {
            discrete.append(r.mMinimum)
            discrete.append(r.mMaximum)
        }
    }
    return (Array(Set(discrete)).sorted(), ranges)
}

func getStreams(deviceID: AudioObjectID, scope: AudioObjectPropertyScope) -> [StreamInfo] {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyStreams,
        mScope: scope,
        mElement: kAudioObjectPropertyElementMain
    )
    var dataSize: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr, dataSize > 0 else {
        return []
    }
    let count = Int(dataSize) / MemoryLayout<AudioStreamID>.stride
    var streamIDs = Array(repeating: AudioStreamID(0), count: count)
    guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &streamIDs) == noErr else {
        return []
    }

    var result: [StreamInfo] = []
    for streamID in streamIDs {
        let directionVal: UInt32? = getPropertyDataOptional(objectID: streamID, selector: kAudioStreamPropertyDirection)
        let direction = (directionVal == 1) ? "Input" : "Output"

        let terminalTypeVal: UInt32? = getPropertyDataOptional(objectID: streamID, selector: kAudioStreamPropertyTerminalType)
        let terminal = terminalTypeVal != nil ? fourCC(terminalTypeVal!) : "Unknown"

        let vFormat: AudioStreamBasicDescription? = getPropertyDataOptional(objectID: streamID, selector: kAudioStreamPropertyVirtualFormat)
        let pFormat: AudioStreamBasicDescription? = getPropertyDataOptional(objectID: streamID, selector: kAudioStreamPropertyPhysicalFormat)
        let streamLat: UInt32? = getPropertyDataOptional(objectID: streamID, selector: kAudioStreamPropertyLatency)

        var availableFormats: [AudioStreamRangedDescription] = []
        var vFormatsAddr = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyAvailableVirtualFormats,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var vSize: UInt32 = 0
        if AudioObjectGetPropertyDataSize(streamID, &vFormatsAddr, 0, nil, &vSize) == noErr, vSize > 0 {
            let rfCount = Int(vSize) / MemoryLayout<AudioStreamRangedDescription>.stride
            var rfList = Array(repeating: AudioStreamRangedDescription(), count: rfCount)
            if AudioObjectGetPropertyData(streamID, &vFormatsAddr, 0, nil, &vSize, &rfList) == noErr {
                availableFormats = rfList
            }
        }

        result.append(StreamInfo(
            streamID: streamID,
            direction: direction,
            terminalType: terminal,
            virtualFormat: vFormat,
            physicalFormat: pFormat,
            streamLatency: streamLat,
            availableVirtualFormats: availableFormats
        ))
    }
    return result
}

func isDefaultDevice(deviceID: AudioObjectID, selector: AudioObjectPropertySelector) -> Bool {
    var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var dataSize = UInt32(MemoryLayout<AudioObjectID>.size)
    var defaultID = AudioObjectID(0)
    let status = AudioObjectGetPropertyData(
        AudioObjectID(kAudioObjectSystemObject),
        &address,
        0,
        nil,
        &dataSize,
        &defaultID
    )
    return status == noErr && defaultID == deviceID
}

func inspectDeviceExtended(_ deviceID: AudioObjectID) -> ExtendedDeviceInfo? {
    guard let name = getString(objectID: deviceID, selector: kAudioObjectPropertyName) else {
        return nil
    }

    let manufacturer = getString(objectID: deviceID, selector: kAudioObjectPropertyManufacturer)
    let uid = getString(objectID: deviceID, selector: kAudioDevicePropertyDeviceUID)
    let modelUID = getString(objectID: deviceID, selector: kAudioDevicePropertyModelUID)
    let transport = getTransportType(deviceID: deviceID)

    let isAliveVal: UInt32? = getPropertyDataOptional(objectID: deviceID, selector: kAudioDevicePropertyDeviceIsAlive)
    let isRunningVal: UInt32? = getPropertyDataOptional(objectID: deviceID, selector: kAudioDevicePropertyDeviceIsRunning)
    let isAlive = isAliveVal == 1
    let isRunning = isRunningVal == 1

    let isDefaultIn = isDefaultDevice(deviceID: deviceID, selector: kAudioHardwarePropertyDefaultInputDevice)
    let isDefaultOut = isDefaultDevice(deviceID: deviceID, selector: kAudioHardwarePropertyDefaultOutputDevice)

    let clockDomain: UInt32? = getPropertyDataOptional(objectID: deviceID, selector: kAudioDevicePropertyClockDomain)
    let curRate: Float64? = getPropertyDataOptional(objectID: deviceID, selector: kAudioDevicePropertyNominalSampleRate)
    let rateInfo = getSampleRateInfo(deviceID: deviceID)

    let inCh = getChannelCount(deviceID: deviceID, scope: kAudioObjectPropertyScopeInput)
    let outCh = getChannelCount(deviceID: deviceID, scope: kAudioObjectPropertyScopeOutput)

    let curBuf: UInt32? = getPropertyDataOptional(objectID: deviceID, selector: kAudioDevicePropertyBufferFrameSize)
    let bufRange: AudioValueRange? = getPropertyDataOptional(objectID: deviceID, selector: kAudioDevicePropertyBufferFrameSizeRange)

    let inLat: UInt32? = inCh > 0 ? getPropertyDataOptional(objectID: deviceID, selector: kAudioDevicePropertyLatency, scope: kAudioObjectPropertyScopeInput) : nil
    let outLat: UInt32? = outCh > 0 ? getPropertyDataOptional(objectID: deviceID, selector: kAudioDevicePropertyLatency, scope: kAudioObjectPropertyScopeOutput) : nil

    let inSafety: UInt32? = inCh > 0 ? getPropertyDataOptional(objectID: deviceID, selector: kAudioDevicePropertySafetyOffset, scope: kAudioObjectPropertyScopeInput) : nil
    let outSafety: UInt32? = outCh > 0 ? getPropertyDataOptional(objectID: deviceID, selector: kAudioDevicePropertySafetyOffset, scope: kAudioObjectPropertyScopeOutput) : nil

    let inStreams = getStreams(deviceID: deviceID, scope: kAudioObjectPropertyScopeInput)
    let outStreams = getStreams(deviceID: deviceID, scope: kAudioObjectPropertyScopeOutput)

    return ExtendedDeviceInfo(
        objectID: deviceID,
        name: name,
        manufacturer: manufacturer,
        uid: uid,
        modelUID: modelUID,
        transportType: transport,
        isAlive: isAlive,
        isRunning: isRunning,
        isDefaultInput: isDefaultIn,
        isDefaultOutput: isDefaultOut,
        clockDomain: clockDomain,
        currentNominalSampleRate: curRate,
        availableSampleRates: rateInfo.discrete,
        sampleRateRanges: rateInfo.ranges,
        inputChannels: inCh,
        outputChannels: outCh,
        currentBufferFrameSize: curBuf,
        bufferFrameSizeRange: bufRange,
        inputLatency: inLat,
        outputLatency: outLat,
        inputSafetyOffset: inSafety,
        outputSafetyOffset: outSafety,
        inputStreams: inStreams,
        outputStreams: outStreams
    )
}

func formatASBD(_ asbd: AudioStreamBasicDescription) -> String {
    let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
    let isSigned = (asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0
    let sampleType = isFloat ? "Float32" : (isSigned ? "Int\(asbd.mBitsPerChannel)" : "Raw \(asbd.mBitsPerChannel)-bit")
    let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
    let interleaving = isNonInterleaved ? "non-interleaved" : "interleaved"
    return "\(sampleType), \(interleaving), \(asbd.mChannelsPerFrame) ch, \(asbd.mBitsPerChannel)-bit (\(fourCC(asbd.mFormatID)))"
}

// MARK: - Main Execution

print("================================================================================")
print("AudioRouter Spike 1.1: Core Audio Stream, Format, Buffer & Clock Discovery")
print("================================================================================")
print("")

let deviceIDs = getDeviceIDs()
print("Discovered \(deviceIDs.count) active Core Audio device(s).")
print("")

for (idx, devID) in deviceIDs.enumerated() {
    guard let dev = inspectDeviceExtended(devID) else {
        print("[\(idx + 1)] Device \(devID): Unable to inspect")
        continue
    }

    print("--------------------------------------------------------------------------------")
    print("[\(idx + 1)] \(dev.name)")
    print("--------------------------------------------------------------------------------")
    print("Identity:")
    print("  Object ID:       \(dev.objectID)")
    print("  UID:             \(dev.uid ?? "Unavailable")")
    print("  Model UID:       \(dev.modelUID ?? "Unavailable")")
    print("  Manufacturer:    \(dev.manufacturer ?? "Unavailable")")
    print("  Transport:       \(dev.transportType ?? "Unavailable")")
    print("  Status:          \(dev.isAlive ? "Alive" : "Dead"), \(dev.isRunning ? "Active/Running" : "Idle")")
    print("  Default Role:    Default Input: \(dev.isDefaultInput ? "YES" : "NO") | Default Output: \(dev.isDefaultOutput ? "YES" : "NO")")

    print("\nSample Rates:")
    if let cur = dev.currentNominalSampleRate {
        print("  Current Rate:    \(String(format: "%.1f Hz", cur))")
    } else {
        print("  Current Rate:    Unavailable")
    }
    if dev.availableSampleRates.isEmpty {
        print("  Available Rates: Unavailable")
    } else {
        print("  Available Rates: " + dev.availableSampleRates.map { String(format: "%.1f Hz", $0) }.joined(separator: ", "))
    }
    if !dev.sampleRateRanges.isEmpty {
        print("  Advertised Ranges: " + dev.sampleRateRanges.map {
            if $0.mMinimum == $0.mMaximum {
                return String(format: "%.1f Hz (discrete)", $0.mMinimum)
            } else {
                return String(format: "%.1f - %.1f Hz (continuous range)", $0.mMinimum, $0.mMaximum)
            }
        }.joined(separator: " | "))
    }

    print("\nBuffer Constraints:")
    if let curBuf = dev.currentBufferFrameSize {
        print("  Current Buffer:  \(curBuf) frames (\(String(format: "%.2f ms @ current rate", Double(curBuf) / (dev.currentNominalSampleRate ?? 44100.0) * 1000.0)))")
    } else {
        print("  Current Buffer:  Unavailable")
    }
    if let r = dev.bufferFrameSizeRange {
        print("  Buffer Range:    \(Int(r.mMinimum)) frames (min) ... \(Int(r.mMaximum)) frames (max)")
    } else {
        print("  Buffer Range:    Unavailable")
    }

    print("\nLatency & Timing:")
    if dev.outputChannels > 0 {
        let devLat = dev.outputLatency ?? 0
        let safety = dev.outputSafetyOffset ?? 0
        print("  Output Device Latency:  \(devLat) frames")
        print("  Output Safety Offset:   \(safety) frames")
        let totalOut = devLat + safety
        let rate = dev.currentNominalSampleRate ?? 44100.0
        print("  Total Hardware Output Latency: \(totalOut) frames (\(String(format: "%.2f ms @ %.0f Hz", Double(totalOut) / rate * 1000.0, rate)))")
    }
    if dev.inputChannels > 0 {
        let devLat = dev.inputLatency ?? 0
        let safety = dev.inputSafetyOffset ?? 0
        print("  Input Device Latency:   \(devLat) frames")
        print("  Input Safety Offset:    \(safety) frames")
        let totalIn = devLat + safety
        let rate = dev.currentNominalSampleRate ?? 44100.0
        print("  Total Hardware Input Latency:  \(totalIn) frames (\(String(format: "%.2f ms @ %.0f Hz", Double(totalIn) / rate * 1000.0, rate)))")
    }

    print("\nClock Information:")
    if let clk = dev.clockDomain {
        let domainDesc = clk == 0 ? "0 (Private / Unsynchronized Clock)" : "\(clk) (Synchronized Domain / 4CC: \(fourCC(clk)))"
        print("  Clock Domain:    \(domainDesc)")
    } else {
        print("  Clock Domain:    Unavailable")
    }

    if dev.outputChannels > 0 {
        print("\nOutput Streams (\(dev.outputStreams.count) stream(s), \(dev.outputChannels) ch total):")
        for (sIdx, stm) in dev.outputStreams.enumerated() {
            print("  [Stream \(sIdx + 1)] Stream ID: \(stm.streamID), Terminal: \(stm.terminalType)")
            if let vFmt = stm.virtualFormat {
                print("    Virtual Format:   \(formatASBD(vFmt)) @ \(String(format: "%.1f Hz", vFmt.mSampleRate))")
            }
            if let pFmt = stm.physicalFormat {
                print("    Physical Format:  \(formatASBD(pFmt)) @ \(String(format: "%.1f Hz", pFmt.mSampleRate))")
            }
            if let stmLat = stm.streamLatency {
                print("    Stream Latency:   \(stmLat) frames")
            }
            if !stm.availableVirtualFormats.isEmpty {
                print("    Available Virtual Formats (\(stm.availableVirtualFormats.count) mode(s)):")
                for rf in stm.availableVirtualFormats {
                    print("      • \(formatASBD(rf.mFormat)) [\(String(format: "%.0f - %.0f Hz", rf.mSampleRateRange.mMinimum, rf.mSampleRateRange.mMaximum))]")
                }
            }
        }
    }

    if dev.inputChannels > 0 {
        print("\nInput Streams (\(dev.inputStreams.count) stream(s), \(dev.inputChannels) ch total):")
        for (sIdx, stm) in dev.inputStreams.enumerated() {
            print("  [Stream \(sIdx + 1)] Stream ID: \(stm.streamID), Terminal: \(stm.terminalType)")
            if let vFmt = stm.virtualFormat {
                print("    Virtual Format:   \(formatASBD(vFmt)) @ \(String(format: "%.1f Hz", vFmt.mSampleRate))")
            }
            if let pFmt = stm.physicalFormat {
                print("    Physical Format:  \(formatASBD(pFmt)) @ \(String(format: "%.1f Hz", pFmt.mSampleRate))")
            }
            if let stmLat = stm.streamLatency {
                print("    Stream Latency:   \(stmLat) frames")
            }
            if !stm.availableVirtualFormats.isEmpty {
                print("    Available Virtual Formats (\(stm.availableVirtualFormats.count) mode(s)):")
                for rf in stm.availableVirtualFormats {
                    print("      • \(formatASBD(rf.mFormat)) [\(String(format: "%.0f - %.0f Hz", rf.mSampleRateRange.mMinimum, rf.mSampleRateRange.mMaximum))]")
                }
            }
        }
    }

    print("")
}
print("================================================================================")
print("End of AudioRouter Spike 1.1 Report")
print("================================================================================")
