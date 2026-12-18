import Foundation
import CoreAudio
import AudioRouterCore

/// Report of reclaimed orphaned Core Audio platform handles.
public struct SanitationReport: Sendable, Equatable {
    public let destroyedTapsCount: Int
    public let destroyedAggregatesCount: Int
    public let errors: [String]

    public init(destroyedTapsCount: Int = 0, destroyedAggregatesCount: Int = 0, errors: [String] = []) {
        self.destroyedTapsCount = destroyedTapsCount
        self.destroyedAggregatesCount = destroyedAggregatesCount
        self.errors = errors
    }

    public var hasReclaimedHandles: Bool {
        destroyedTapsCount > 0 || destroyedAggregatesCount > 0
    }
}

/// Protocol for sweeping and reclaiming orphaned HAL handles (process taps and aggregate devices)
/// left behind by abnormal termination, crashes, or ungraceful shutdown.
public protocol HandleSanitizing: Sendable {
    func sanitize() async -> SanitationReport
}

/// Production Core Audio HAL handle sanitizer querying live hardware objects.
public final class CoreAudioHandleSanitizer: HandleSanitizing, @unchecked Sendable {
    // Four-character code 'taps' for process tap list property if exposed by HAL
    private let kAudioHardwarePropertyProcessTapListSelector: AudioObjectPropertySelector = 0x74617073
    private let kAudioTapPropertyUIDSelector: AudioObjectPropertySelector = 0x74756964 // 'tuid'

    public init() {}

    public func sanitize() async -> SanitationReport {
        var destroyedTaps = 0
        var destroyedAggs = 0
        var errors: [String] = []

        // 1. Reclaim orphaned aggregate devices created by prior AudioRouter sessions
        let aggsResult = reclaimAggregateDevices()
        destroyedAggs += aggsResult.destroyed
        errors.append(contentsOf: aggsResult.errors)

        // 2. Reclaim orphaned process taps if queryable via HAL
        let tapsResult = reclaimProcessTaps()
        destroyedTaps += tapsResult.destroyed
        errors.append(contentsOf: tapsResult.errors)

        return SanitationReport(
            destroyedTapsCount: destroyedTaps,
            destroyedAggregatesCount: destroyedAggs,
            errors: errors
        )
    }

    private func reclaimProcessTaps() -> (destroyed: Int, errors: [String]) {
        var destroyed = 0
        var errors: [String] = []

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessTapListSelector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        )

        guard sizeStatus == noErr, dataSize > 0 else {
            return (0, [])
        }

        let count = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        var tapIDs = [AudioObjectID](repeating: 0, count: count)
        let getStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &tapIDs
        )

        guard getStatus == noErr else {
            return (0, [])
        }

        for tapID in tapIDs {
            var uidAddress = AudioObjectPropertyAddress(
                mSelector: kAudioTapPropertyUIDSelector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var uidCF: CFString? = nil
            var uidSize = UInt32(MemoryLayout<CFString?>.size)
            let uidStatus = withUnsafeMutablePointer(to: &uidCF) { ptr in
                AudioObjectGetPropertyData(tapID, &uidAddress, 0, nil, &uidSize, ptr)
            }

            let uidString = (uidStatus == noErr && uidCF != nil) ? (uidCF! as String) : ""
            if uidString.hasPrefix("com.audiorouter.") || uidString.contains("AudioRouter") {
                let destroyStatus = AudioHardwareDestroyProcessTap(tapID)
                if destroyStatus == noErr {
                    destroyed += 1
                } else {
                    errors.append("Failed to destroy tap \(tapID): \(destroyStatus)")
                }
            }
        }

        return (destroyed, errors)
    }

    private func reclaimAggregateDevices() -> (destroyed: Int, errors: [String]) {
        var destroyed = 0
        var errors: [String] = []

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        )

        guard sizeStatus == noErr, dataSize > 0 else {
            return (0, [])
        }

        let count = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        var deviceIDs = [AudioObjectID](repeating: 0, count: count)
        let getStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceIDs
        )

        guard getStatus == noErr else {
            return (0, ["Failed to read Devices: \(getStatus)"])
        }

        for deviceID in deviceIDs {
            var uidAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceUID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var uidCF: CFString? = nil
            var uidSize = UInt32(MemoryLayout<CFString?>.size)
            let uidStatus = withUnsafeMutablePointer(to: &uidCF) { ptr in
                AudioObjectGetPropertyData(deviceID, &uidAddress, 0, nil, &uidSize, ptr)
            }

            let uidString = (uidStatus == noErr && uidCF != nil) ? (uidCF! as String) : ""
            if uidString.hasPrefix("AudioRouterAggregate_") || uidString.hasPrefix("com.audiorouter.aggregate.") {
                let destroyStatus = AudioHardwareDestroyAggregateDevice(deviceID)
                if destroyStatus == noErr {
                    destroyed += 1
                } else {
                    errors.append("Failed to destroy aggregate device \(deviceID): \(destroyStatus)")
                }
            }
        }

        return (destroyed, errors)
    }
}

/// Controllable mock handle sanitizer for deterministic testing.
public actor MockHandleSanitizer: HandleSanitizing {
    private var orphanedTapsCount: Int
    private var orphanedAggregatesCount: Int
    private(set) public var sanitizeCallCount: Int = 0

    public init(orphanedTapsCount: Int = 0, orphanedAggregatesCount: Int = 0) {
        self.orphanedTapsCount = orphanedTapsCount
        self.orphanedAggregatesCount = orphanedAggregatesCount
    }

    public func setOrphans(taps: Int, aggregates: Int) {
        self.orphanedTapsCount = taps
        self.orphanedAggregatesCount = aggregates
    }

    public func sanitize() async -> SanitationReport {
        sanitizeCallCount += 1
        let report = SanitationReport(
            destroyedTapsCount: orphanedTapsCount,
            destroyedAggregatesCount: orphanedAggregatesCount,
            errors: []
        )
        orphanedTapsCount = 0
        orphanedAggregatesCount = 0
        return report
    }
}
