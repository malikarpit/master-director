import Foundation
import CoreAudio
import AudioRouterCore

/// Opaque handle representing an active private aggregate device.
public struct AggregateHandle: Sendable, Hashable {
    public let objectID: AudioObjectID
    public let tapUIDs: [String]
    public let outputUID: DeviceUID

    /// Primary tap UID (for single-tap compatibility).
    public var tapUID: String {
        tapUIDs.first ?? ""
    }

    public init(objectID: AudioObjectID, tapUIDs: [String], outputUID: DeviceUID) {
        self.objectID = objectID
        self.tapUIDs = tapUIDs
        self.outputUID = outputUID
    }

    public init(objectID: AudioObjectID, tapUID: String, outputUID: DeviceUID) {
        self.init(objectID: objectID, tapUIDs: [tapUID], outputUID: outputUID)
    }
}

/// Actor managing the lifecycle of private aggregate devices combining one or more tap input streams
/// and a physical/virtual output device (Phase 3).
public actor AggregateDeviceManager {
    private var activeAggregates: [AudioObjectID: AggregateHandle] = [:]

    /// Optional closure override for HAL aggregate creation in unit tests.
    public var aggregateCreator: ((_ tapUIDs: [String], _ outputDeviceUID: DeviceUID, _ name: String) throws -> AggregateHandle)?
    /// Optional closure override for HAL aggregate destruction in unit tests.
    public var aggregateDestroyer: ((_ handle: AggregateHandle) -> Void)?

    public func setAggregateHooks(
        creator: ((_ tapUIDs: [String], _ outputDeviceUID: DeviceUID, _ name: String) throws -> AggregateHandle)?,
        destroyer: ((_ handle: AggregateHandle) -> Void)?
    ) {
        self.aggregateCreator = creator
        self.aggregateDestroyer = destroyer
    }

    public init() {}

    /// Creates a combined private aggregate device wrapping multiple process taps (input streams)
    /// and a physical output device (output sub-device).
    public func createCombinedAggregate(
        tapUIDs: [String],
        outputDeviceUID: DeviceUID,
        name: String = "AudioRouter"
    ) async throws -> AggregateHandle {
        if let customCreator = aggregateCreator {
            let handle = try customCreator(tapUIDs, outputDeviceUID, name)
            activeAggregates[handle.objectID] = handle
            return handle
        }

        let tapEntries = tapUIDs.map { [kAudioSubTapUIDKey: $0] }
        let subDeviceEntry: [String: Any] = [kAudioSubDeviceUIDKey: outputDeviceUID.rawValue]

        let aggregateUID = "com.audiorouter.aggregate.\(UUID().uuidString)"
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: tapEntries,
            kAudioAggregateDeviceSubDeviceListKey: [subDeviceEntry],
            kAudioAggregateDeviceMainSubDeviceKey: outputDeviceUID.rawValue
        ]

        var aggregateID = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregateID)
        guard status == noErr, aggregateID != AudioObjectID(kAudioObjectUnknown) else {
            throw AudioRouterError.aggregateCreationFailed(status)
        }

        // Validate that streams exist
        let inputStreams = coreAudioStreamCount(aggregateID, scope: kAudioObjectPropertyScopeInput)
        let outputStreams = coreAudioStreamCount(aggregateID, scope: kAudioObjectPropertyScopeOutput)

        guard inputStreams > 0 else {
            _ = AudioHardwareDestroyAggregateDevice(aggregateID)
            throw AudioRouterError.aggregateNoInputStreams
        }
        guard outputStreams > 0 else {
            _ = AudioHardwareDestroyAggregateDevice(aggregateID)
            throw AudioRouterError.aggregateNoOutputStreams
        }

        let handle = AggregateHandle(objectID: aggregateID, tapUIDs: tapUIDs, outputUID: outputDeviceUID)
        activeAggregates[aggregateID] = handle
        return handle
    }

    /// Convenience wrapper for creating an aggregate device wrapping a single process tap.
    public func createCombinedAggregate(
        tapUID: String,
        outputDeviceUID: DeviceUID,
        name: String = "AudioRouter"
    ) async throws -> AggregateHandle {
        try await createCombinedAggregate(tapUIDs: [tapUID], outputDeviceUID: outputDeviceUID, name: name)
    }

    /// Destroys a previously created combined aggregate device.
    public func destroyAggregate(_ handle: AggregateHandle) async {
        activeAggregates.removeValue(forKey: handle.objectID)
        if let customDestroyer = aggregateDestroyer {
            customDestroyer(handle)
        } else {
            let status = AudioHardwareDestroyAggregateDevice(handle.objectID)
            if status != noErr {
                print("[AggregateDeviceManager] Warning: failed to destroy aggregate device \(handle.objectID): \(status)")
            }
        }
    }

    /// Number of active aggregates currently managed.
    public var activeAggregateCount: Int {
        activeAggregates.count
    }
}
