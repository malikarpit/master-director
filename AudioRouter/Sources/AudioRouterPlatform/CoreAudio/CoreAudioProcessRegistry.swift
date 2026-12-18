import Foundation
import CoreAudio
import AppKit
import AudioRouterCore

private final class ProcessCallbackBox: @unchecked Sendable {
    var action: (@Sendable () -> Void)?
}

private func processListHALListener(
    _ inObjectID: AudioObjectID,
    _ inNumberAddresses: UInt32,
    _ inAddresses: UnsafePointer<AudioObjectPropertyAddress>,
    _ inClientData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let inClientData else { return noErr }
    let box = Unmanaged<ProcessCallbackBox>.fromOpaque(inClientData).takeUnretainedValue()
    box.action?()
    return noErr
}

/// Actor-isolated registry of Core Audio audio-producing processes.
/// Observes `kAudioHardwarePropertyProcessObjectList` and groups processes by bundle ID.
public actor CoreAudioProcessRegistry: ProcessProviding {
    private var processes: [AudioObjectID: ProcessRecord] = [:]
    private var continuations: [UUID: AsyncStream<[ProcessRecord]>.Continuation] = [:]
    private let eventBus: EventBus?

    private var listenerBox: ProcessCallbackBox?
    private var isListening = false

    public init(eventBus: EventBus? = nil) {
        self.eventBus = eventBus
    }

    /// Starts observing HAL process object list changes.
    public func start() {
        guard !isListening else { return }
        isListening = true

        let box = ProcessCallbackBox()
        self.listenerBox = box

        box.action = { [weak self] in
            Task { [weak self] in
                await self?.reconcileProcesses()
            }
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let opaque = Unmanaged.passUnretained(box).toOpaque()
        let status = AudioObjectAddPropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            processListHALListener,
            opaque
        )
        if status != noErr {
            print("[CoreAudioProcessRegistry] Warning: failed to add process list listener: \(status)")
        }

        reconcileProcesses()
    }

    /// Stops observing HAL process list changes.
    public func stop() {
        guard isListening, let box = listenerBox else { return }
        isListening = false

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let opaque = Unmanaged.passUnretained(box).toOpaque()
        _ = AudioObjectRemovePropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            processListHALListener,
            opaque
        )
        self.listenerBox = nil
    }

    deinit {
        if let box = listenerBox {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyProcessObjectList,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let opaque = Unmanaged.passUnretained(box).toOpaque()
            _ = AudioObjectRemovePropertyListener(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                processListHALListener,
                opaque
            )
        }
    }

    public func reconcileProcesses() {
        let objectIDs = enumerateHALProcessIDs()
        var newMap: [AudioObjectID: ProcessRecord] = [:]

        for objectID in objectIDs {
            if let record = queryProcess(objectID) {
                newMap[objectID] = record
            }
        }

        let oldMap = self.processes
        self.processes = newMap

        if let eventBus {
            for (id, record) in newMap where oldMap[id] == nil {
                Task { [eventBus] in
                    await eventBus.publish(ProcessAppeared(process: record))
                }
            }
            for (id, _) in oldMap where newMap[id] == nil {
                Task { [eventBus] in
                    await eventBus.publish(ProcessDisappeared(processObjectID: PlatformObjectHandle(audioObjectID: id)))
                }
            }
        }

        let snapshot = Array(newMap.values)
        for continuation in continuations.values {
            continuation.yield(snapshot)
        }
    }

    private func enumerateHALProcessIDs() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard let size = coreAudioPropertySize(system, selector: kAudioHardwarePropertyProcessObjectList),
              size > 0 else {
            return []
        }
        return coreAudioArrayProperty(system, selector: kAudioHardwarePropertyProcessObjectList) ?? []
    }

    private func queryProcess(_ objectID: AudioObjectID) -> ProcessRecord? {
        guard let pid: pid_t = coreAudioScalarProperty(objectID, selector: kAudioProcessPropertyPID) else {
            return nil
        }

        var bundleIDStr = coreAudioStringProperty(objectID, selector: kAudioProcessPropertyBundleID)
        if bundleIDStr == nil, let app = NSRunningApplication(processIdentifier: pid) {
            bundleIDStr = app.bundleIdentifier
        }

        let isRunningVal: UInt32? = coreAudioScalarProperty(objectID, selector: kAudioProcessPropertyIsRunning)
        let isRunning = (isRunningVal ?? 0) != 0

        return ProcessRecord(
            processObjectID: PlatformObjectHandle(audioObjectID: objectID),
            pid: pid,
            bundleID: bundleIDStr.map { BundleID($0) },
            isRunning: isRunning
        )
    }

    // ── ProcessProviding conformance ──

    public func observeProcesses() -> AsyncStream<[ProcessRecord]> {
        if !isListening {
            start()
        }
        let id = UUID()
        let current = Array(processes.values)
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

    public func currentProcesses() async -> [ProcessRecord] {
        if !isListening {
            start()
        }
        return Array(processes.values)
    }

    public func process(for pid: pid_t) async -> ProcessRecord? {
        if !isListening {
            start()
        }
        return processes.values.first { $0.pid == pid }
    }

    public func applications() async -> [ApplicationIdentity] {
        if !isListening {
            start()
        }
        // Group by bundleID (filter out nil bundles)
        let byBundle = Dictionary(grouping: Array(processes.values)) { $0.bundleID }

        return byBundle.compactMap { (bundle, procs) -> ApplicationIdentity? in
            guard let bundle else { return nil }
            let appName = NSRunningApplication(processIdentifier: procs[0].pid)?.localizedName ?? bundle.rawValue
            return ApplicationIdentity(
                bundleID: bundle,
                displayName: appName,
                processInstances: procs
            )
        }
    }

    private func removeObserver(id: UUID) {
        continuations.removeValue(forKey: id)
    }
}
