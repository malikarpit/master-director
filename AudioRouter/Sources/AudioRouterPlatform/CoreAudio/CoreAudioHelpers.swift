import Foundation
import CoreAudio
import AudioRouterCore

// MARK: - Core Audio Property Accessors

public func coreAudioPropertySize(
    _ objectID: AudioObjectID,
    selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
    element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
) -> UInt32? {
    var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    var size: UInt32 = 0
    let status = AudioObjectGetPropertyDataSize(objectID, &addr, 0, nil, &size)
    return status == noErr ? size : nil
}

public func coreAudioScalarProperty<T>(
    _ objectID: AudioObjectID,
    selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
    element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
) -> T? {
    var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    var size = UInt32(MemoryLayout<T>.stride)
    let raw = UnsafeMutableRawPointer.allocate(
        byteCount: MemoryLayout<T>.stride,
        alignment: MemoryLayout<T>.alignment
    )
    defer { raw.deallocate() }
    let status = AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, raw)
    guard status == noErr else { return nil }
    return raw.load(as: T.self)
}

public func coreAudioArrayProperty<T>(
    _ objectID: AudioObjectID,
    selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
    element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
) -> [T]? {
    var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(objectID, &addr, 0, nil, &size) == noErr, size > 0 else {
        return nil
    }
    let count = Int(size) / MemoryLayout<T>.stride
    guard count > 0 else { return [] }

    let raw = UnsafeMutableRawPointer.allocate(
        byteCount: Int(size),
        alignment: MemoryLayout<T>.alignment
    )
    defer { raw.deallocate() }

    let status = AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, raw)
    guard status == noErr else { return nil }

    let actualCount = Int(size) / MemoryLayout<T>.stride
    let typed = raw.bindMemory(to: T.self, capacity: actualCount)
    return Array(UnsafeBufferPointer(start: typed, count: actualCount))
}

public func coreAudioStringProperty(
    _ objectID: AudioObjectID,
    selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
    element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
) -> String? {
    var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    var size = UInt32(MemoryLayout<CFString?>.size)
    var ref: Unmanaged<CFString>? = nil
    let status = AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, &ref)
    guard status == noErr, let unmanaged = ref else { return nil }
    return unmanaged.takeRetainedValue() as String
}

public func coreAudioHasProperty(
    _ objectID: AudioObjectID,
    selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
    element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
) -> Bool {
    var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    return AudioObjectHasProperty(objectID, &addr)
}

public func coreAudioChannelCount(
    _ objectID: AudioObjectID,
    scope: AudioObjectPropertyScope
) -> Int {
    var addr = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyStreamConfiguration,
        mScope: scope,
        mElement: kAudioObjectPropertyElementMain
    )
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(objectID, &addr, 0, nil, &size) == noErr, size > 0 else {
        return 0
    }
    let raw = UnsafeMutableRawPointer.allocate(
        byteCount: Int(size),
        alignment: MemoryLayout<AudioBufferList>.alignment
    )
    defer { raw.deallocate() }

    guard AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, raw) == noErr else {
        return 0
    }
    let list = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
    let buffers = UnsafeMutableAudioBufferListPointer(list)
    return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
}

public func coreAudioStreamCount(
    _ objectID: AudioObjectID,
    scope: AudioObjectPropertyScope
) -> Int {
    var addr = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyStreams,
        mScope: scope,
        mElement: kAudioObjectPropertyElementMain
    )
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(objectID, &addr, 0, nil, &size) == noErr, size > 0 else {
        return 0
    }
    return Int(size) / MemoryLayout<AudioStreamID>.stride
}

public func coreAudioTransportType(_ objectID: AudioObjectID) -> TransportType {
    guard let transport: UInt32 = coreAudioScalarProperty(objectID, selector: kAudioDevicePropertyTransportType) else {
        return .unknown
    }
    switch transport {
    case kAudioDeviceTransportTypeBuiltIn: return .builtIn
    case kAudioDeviceTransportTypePCI: return .pci
    case kAudioDeviceTransportTypeUSB: return .usb
    case kAudioDeviceTransportTypeFireWire: return .firewire
    case kAudioDeviceTransportTypeBluetooth: return .bluetooth
    case kAudioDeviceTransportTypeBluetoothLE: return .bluetoothLE
    case kAudioDeviceTransportTypeHDMI: return .hdmi
    case kAudioDeviceTransportTypeDisplayPort: return .displayPort
    case kAudioDeviceTransportTypeAirPlay: return .airPlay
    case kAudioDeviceTransportTypeAVB: return .avb
    case kAudioDeviceTransportTypeThunderbolt: return .thunderbolt
    case 0x76697274: return .virtual // 'virt'
    case 0x61676772: return .aggregate // 'aggr'
    default: return .unknown
    }
}

public func coreAudioAvailableSampleRates(_ objectID: AudioObjectID) -> [SampleRateRange] {
    let ranges: [AudioValueRange] = coreAudioArrayProperty(
        objectID,
        selector: kAudioDevicePropertyAvailableNominalSampleRates
    ) ?? []
    return ranges.map { SampleRateRange(minimum: $0.mMinimum, maximum: $0.mMaximum) }
}

public func coreAudioBufferFrameRange(_ objectID: AudioObjectID) -> ClosedRange<UInt32> {
    if let range: AudioValueRange = coreAudioScalarProperty(objectID, selector: kAudioDevicePropertyBufferFrameSizeRange) {
        let minVal = max(1, UInt32(range.mMinimum))
        let maxVal = max(minVal, UInt32(range.mMaximum))
        return minVal...maxVal
    }
    return 14...4096
}
