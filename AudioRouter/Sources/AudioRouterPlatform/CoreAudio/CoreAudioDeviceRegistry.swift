import Foundation
import CoreAudio
import AudioRouterCore

private final class CallbackBox: @unchecked Sendable {
    var action: (@Sendable () -> Void)?
}

private func globalHALListener(
    _ inObjectID: AudioObjectID,
    _ inNumberAddresses: UInt32,
    _ inAddresses: UnsafePointer<AudioObjectPropertyAddress>,
    _ inClientData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let inClientData else { return noErr }
    let box = Unmanaged<CallbackBox>.fromOpaque(inClientData).takeUnretainedValue()
    box.action?()
    return noErr
}

/// Actor-isolated registry of Core Audio devices.
/// Uses HAL property listeners for event-driven reconciliation.
public actor CoreAudioDeviceRegistry: DeviceProviding {
    private var devices: [DeviceUID: DeviceRecord] = [:]
    private var continuations: [UUID: AsyncStream<[DeviceRecord]>.Continuation] = [:]
    private let eventBus: EventBus?

    private var listenerBox: CallbackBox?
    private var deviceListenerBoxes: [AudioObjectID: CallbackBox] = [:]
    private var isListening = false

    public init(eventBus: EventBus? = nil) {
        self.eventBus = eventBus
    }

    /// Starts observing Core Audio HAL hardware changes and performs initial scan.
    public func start() {
        guard !isListening else { return }
        isListening = true

        let box = CallbackBox()
        self.listenerBox = box

        box.action = { [weak self] in
            Task { [weak self] in
                await self?.reconcileDevices()
            }
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let opaque = Unmanaged.passUnretained(box).toOpaque()
        let status = AudioObjectAddPropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            globalHALListener,
            opaque
        )
        if status != noErr {
            print("[CoreAudioDeviceRegistry] Warning: failed to add HAL device listener: \(status)")
        }

        reconcileDevices()
    }

    /// Stops observing HAL hardware changes.
    public func stop() {
        guard isListening, let box = listenerBox else { return }
        isListening = false

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let opaque = Unmanaged.passUnretained(box).toOpaque()
        _ = AudioObjectRemovePropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            globalHALListener,
            opaque
        )
        removeAllDeviceListeners()
        self.listenerBox = nil
    }

    deinit {
        if let box = listenerBox {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let opaque = Unmanaged.passUnretained(box).toOpaque()
            _ = AudioObjectRemovePropertyListener(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                globalHALListener,
                opaque
            )
        }
        for (objectID, box) in deviceListenerBoxes {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsAlive,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListener(
                objectID,
                &address,
                globalHALListener,
                Unmanaged.passUnretained(box).toOpaque()
            )
        }
    }

    // ── Device Querying & Reconciliation ──

    public func reconcileDevices() {
        let objectIDs = enumerateHALDeviceIDs()
        reconcileDeviceLivenessListeners(for: objectIDs)
        var liveDevices: [DeviceUID: DeviceRecord] = [:]

        for objectID in objectIDs {
            if let record = queryDevice(objectID) {
                liveDevices[record.uid] = record
            }
        }

        let oldDevices = self.devices

        // 1. Process active and reconnected devices
        for (uid, liveRecord) in liveDevices {
            if let previous = oldDevices[uid] {
                if !previous.isAlive && liveRecord.isAlive {
                    // Reconnection: same persistent UID, rebind to new runtime objectID
                    self.devices[uid] = liveRecord
                    if let eventBus {
                        Task { [eventBus] in
                            await eventBus.publish(DeviceAppeared(device: liveRecord))
                        }
                    }
                } else if previous != liveRecord {
                    self.devices[uid] = liveRecord
                    if let eventBus {
                        Task { [eventBus] in
                            await eventBus.publish(DevicePropertyChanged(uid: uid, device: liveRecord))
                        }
                    }
                }
            } else {
                // First appearance of device
                self.devices[uid] = liveRecord
                if let eventBus {
                    Task { [eventBus] in
                        await eventBus.publish(DeviceAppeared(device: liveRecord))
                    }
                }
            }
        }

        // 2. Process disconnected devices: retain logical DeviceRecord with isAlive = false
        for (uid, previous) in oldDevices where liveDevices[uid] == nil {
            if previous.isAlive {
                var offlineRecord = previous
                offlineRecord.isAlive = false
                offlineRecord.objectID = PlatformObjectHandle(audioObjectID: AudioObjectID(kAudioObjectUnknown))
                self.devices[uid] = offlineRecord
                if let eventBus {
                    Task { [eventBus] in
                        await eventBus.publish(DeviceDisappeared(uid: uid))
                    }
                }
            }
        }

        let snapshot = Array(self.devices.values)
        for continuation in continuations.values {
            continuation.yield(snapshot)
        }
    }

    private func enumerateHALDeviceIDs() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard let size = coreAudioPropertySize(system, selector: kAudioHardwarePropertyDevices),
              size > 0 else {
            return []
        }
        return coreAudioArrayProperty(system, selector: kAudioHardwarePropertyDevices) ?? []
    }

    private func queryDevice(_ objectID: AudioObjectID) -> DeviceRecord? {
        guard let uidString = coreAudioStringProperty(objectID, selector: kAudioDevicePropertyDeviceUID) else {
            return nil
        }
        let uid = DeviceUID(uidString)
        let name = coreAudioStringProperty(objectID, selector: kAudioObjectPropertyName) ?? "Unknown Device"
        let manufacturer = coreAudioStringProperty(objectID, selector: kAudioObjectPropertyManufacturer) ?? "Apple Inc."
        let transport = coreAudioTransportType(objectID)

        let inputChannels = coreAudioChannelCount(objectID, scope: kAudioObjectPropertyScopeInput)
        let outputChannels = coreAudioChannelCount(objectID, scope: kAudioObjectPropertyScopeOutput)

        let direction: DeviceDirection
        if inputChannels > 0 && outputChannels > 0 {
            direction = .duplex
        } else if inputChannels > 0 {
            direction = .input
        } else {
            direction = .output
        }

        let nominalSampleRate: Float64 = coreAudioScalarProperty(
            objectID,
            selector: kAudioDevicePropertyNominalSampleRate
        ) ?? 48000.0

        let availableRates = coreAudioAvailableSampleRates(objectID)
        let bufferFrameSize: UInt32 = coreAudioScalarProperty(
            objectID,
            selector: kAudioDevicePropertyBufferFrameSize
        ) ?? 512
        let bufferFrameRange = coreAudioBufferFrameRange(objectID)

        let latency: UInt32 = coreAudioScalarProperty(
            objectID,
            selector: kAudioDevicePropertyLatency,
            scope: kAudioObjectPropertyScopeOutput
        ) ?? 0

        let safetyOffset: UInt32 = coreAudioScalarProperty(
            objectID,
            selector: kAudioDevicePropertySafetyOffset,
            scope: kAudioObjectPropertyScopeOutput
        ) ?? 0

        let clockDomain: UInt32 = coreAudioScalarProperty(
            objectID,
            selector: kAudioDevicePropertyClockDomain
        ) ?? 0

        let aliveRaw: UInt32 = coreAudioScalarProperty(
            objectID,
            selector: kAudioDevicePropertyDeviceIsAlive
        ) ?? 1
        let isAlive = aliveRaw != 0

        let runningRaw: UInt32 = coreAudioScalarProperty(
            objectID,
            selector: kAudioDevicePropertyDeviceIsRunning
        ) ?? 0
        let isRunning = runningRaw != 0

        return DeviceRecord(
            uid: uid,
            objectID: PlatformObjectHandle(audioObjectID: objectID),
            name: name,
            manufacturer: manufacturer,
            transportType: transport,
            direction: direction,
            nominalSampleRate: nominalSampleRate,
            availableSampleRates: availableRates,
            inputChannelCount: inputChannels,
            outputChannelCount: outputChannels,
            bufferFrameSize: bufferFrameSize,
            bufferFrameRange: bufferFrameRange,
            latency: latency,
            safetyOffset: safetyOffset,
            clockDomain: clockDomain,
            isAlive: isAlive,
            isRunning: isRunning
        )
    }

    // ── DeviceProviding conformance ──

    public func observeDevices() -> AsyncStream<[DeviceRecord]> {
        if !isListening {
            start()
        }
        let id = UUID()
        let current = Array(devices.values)
        return AsyncStream { continuation in
            continuation.yield(current)
            continuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { [weak self] in
                    await self?.removeObserver(id: id)
                }
            }
        }
    }

    public func currentDevices() async -> [DeviceRecord] {
        if !isListening {
            start()
        }
        return Array(devices.values)
    }

    public func device(for uid: DeviceUID) async -> DeviceRecord? {
        if !isListening {
            start()
        }
        return devices[uid]
    }

    public func defaultOutputDeviceUID() async -> DeviceUID? {
        if !isListening {
            start()
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard let defaultID: AudioObjectID = coreAudioScalarProperty(
            system,
            selector: kAudioHardwarePropertyDefaultOutputDevice
        ) else {
            return nil
        }
        guard let uidStr = coreAudioStringProperty(defaultID, selector: kAudioDevicePropertyDeviceUID) else {
            return nil
        }
        return DeviceUID(uidStr)
    }

    private func removeObserver(id: UUID) {
        continuations.removeValue(forKey: id)
    }

    /// In addition to the global device-list listener, subscribe to each
    /// device's liveness property. A disconnected device can remain in the
    /// hardware list briefly, so list observation alone is insufficient.
    private func reconcileDeviceLivenessListeners(for objectIDs: [AudioObjectID]) {
        let currentIDs = Set(objectIDs)

        let staleListeners = deviceListenerBoxes.filter { !currentIDs.contains($0.key) }
        for (objectID, box) in staleListeners {
            removeDeviceListener(objectID: objectID, box: box)
            deviceListenerBoxes.removeValue(forKey: objectID)
        }

        for objectID in objectIDs where deviceListenerBoxes[objectID] == nil {
            let box = CallbackBox()
            box.action = { [weak self] in
                Task { [weak self] in
                    await self?.reconcileDevices()
                }
            }
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsAlive,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let status = AudioObjectAddPropertyListener(
                objectID,
                &address,
                globalHALListener,
                Unmanaged.passUnretained(box).toOpaque()
            )
            if status == noErr {
                deviceListenerBoxes[objectID] = box
            } else {
                print("[CoreAudioDeviceRegistry] Warning: failed to observe device \(objectID) liveness: \(status)")
            }
        }
    }

    private func removeAllDeviceListeners() {
        for (objectID, box) in deviceListenerBoxes {
            removeDeviceListener(objectID: objectID, box: box)
        }
        deviceListenerBoxes.removeAll()
    }

    private func removeDeviceListener(objectID: AudioObjectID, box: CallbackBox) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectRemovePropertyListener(
            objectID,
            &address,
            globalHALListener,
            Unmanaged.passUnretained(box).toOpaque()
        )
    }
}
