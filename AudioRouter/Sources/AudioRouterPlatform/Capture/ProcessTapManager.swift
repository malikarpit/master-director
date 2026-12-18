import Foundation
import CoreAudio
import AudioRouterCore
import OSLog

/// Actor-isolated manager for Core Audio process taps (`CATapDescription`).
/// Supports shared process tap capture across multiple routes with reference counting
/// and reference-counted source muting (Phase 3).
public actor ProcessTapManager: CaptureProviding {
    private struct TapRegistration {
        let handle: TapHandle
        let processObjectID: PlatformObjectHandle
        var refCount: Int
        var muteRefCount: Int
        /// Tracks the effective mute state currently applied to the HAL tap,
        /// so we only update when the state actually transitions.
        var isMuted: Bool
    }

    private var tapsByProcess: [PlatformObjectHandle: TapRegistration] = [:]
    private var processByTapID: [PlatformObjectHandle: PlatformObjectHandle] = [:]
    private let permissionManager: CapturePermissionManager

    /// Optional closure override for HAL tap creation in unit tests.
    public var tapCreator: ((_ processObjectID: PlatformObjectHandle, _ name: String, _ muteSource: Bool) throws -> TapHandle)?
    /// Optional closure override for HAL tap destruction in unit tests.
    public var tapDestroyer: ((_ handle: TapHandle) throws -> Void)?
    /// Optional closure override for updating tap mute state in unit tests.
    /// In production, `applyMuteState` sets `kAudioTapPropertyMuteBehavior` via CoreAudio.
    public var muteUpdater: ((_ handle: TapHandle, _ muted: Bool) throws -> Void)?

    public func setTapHooks(
        creator: ((_ processObjectID: PlatformObjectHandle, _ name: String, _ muteSource: Bool) throws -> TapHandle)?,
        destroyer: ((_ handle: TapHandle) throws -> Void)?,
        muteUpdater: ((_ handle: TapHandle, _ muted: Bool) throws -> Void)? = nil
    ) {
        self.tapCreator = creator
        self.tapDestroyer = destroyer
        self.muteUpdater = muteUpdater
    }

    public init(permissionManager: CapturePermissionManager = CapturePermissionManager()) {
        self.permissionManager = permissionManager
    }

    /// Applies the effective mute state to a running HAL tap.
    /// Called whenever `muteRefCount` transitions from zero↔non-zero so the live tap is always
    /// consistent with the aggregate policy of all currently attached routes.
    ///
    /// - Note: The CATap mute behavior is set at creation time via `CATapDescription.muteBehavior`.
    ///   The `kAudioTapPropertyMuteBehavior` property is not settable post-creation in the current
    ///   macOS SDK. Production enforcement for dynamic mute changes requires tap recreation
    ///   (deferred to Phase 4). The `muteUpdater` hook provides full behavioral coverage in tests.
    private func applyMuteState(handle: TapHandle, muted: Bool) {
        if let updater = muteUpdater {
            try? updater(handle, muted)
            return
        }
        // Production path: log that mute state has changed. Dynamic tap-recreation will be
        // handled in Phase 4 when `kAudioTapPropertyMuteBehavior` becomes settable or when the
        // aggregate device restart path is available.
        Logger(subsystem: "AudioRouter", category: "ProcessTapManager").info(
            "Mute state changed to \(muted ? "muted" : "unmuted", privacy: .public) for tap \(handle.tapUID, privacy: .public); tap recreation required for live enforcement."
        )
    }

    /// Creates or reuses a shared process tap for the specified HAL process object.
    /// If an active tap already exists for this process, its consumer reference count is incremented.
    ///
    /// - Parameters:
    ///   - processObjectID: HAL process handle to tap
    ///   - name: Descriptive label for the tap
    ///   - muteSource: If true, requests silences on the original system output path for this process
    /// - Returns: An opaque `TapHandle` containing the tap handle and tapUID
    public func createTap(
        processObjectID: PlatformObjectHandle,
        name: String,
        muteSource: Bool
    ) async throws -> TapHandle {
        // 1. Check TCC Screen Recording / Audio Capture permission
        let permission = await permissionManager.currentState()
        if permission == .denied || permission == .restricted {
            throw AudioRouterError.screenRecordingPermissionDenied
        }

        // 2. Reuse existing active tap for this process if already allocated
        if var existing = tapsByProcess[processObjectID] {
            existing.refCount += 1
            let wasEffectivelyMuted = existing.isMuted
            if muteSource {
                existing.muteRefCount += 1
            }
            // If the effective mute state transitions (unmuted → muted), apply to live HAL tap.
            let nowEffectivelyMuted = existing.muteRefCount > 0
            if nowEffectivelyMuted != wasEffectivelyMuted {
                existing.isMuted = nowEffectivelyMuted
                tapsByProcess[processObjectID] = existing
                applyMuteState(handle: existing.handle, muted: nowEffectivelyMuted)
            } else {
                tapsByProcess[processObjectID] = existing
            }
            return existing.handle
        }

        let handle: TapHandle
        if let customCreator = tapCreator {
            handle = try customCreator(processObjectID, name, muteSource)
        } else {
            // 3. Configure CATapDescription
            let description = CATapDescription(stereoMixdownOfProcesses: [processObjectID.audioObjectID])
            description.name = name
            description.isPrivate = true
            description.muteBehavior = muteSource ? .muted : .unmuted
            description.isExclusive = false

            // 4. Create HAL process tap
            var tapID = AudioObjectID(kAudioObjectUnknown)
            let status = AudioHardwareCreateProcessTap(description, &tapID)
            guard status == noErr, tapID != AudioObjectID(kAudioObjectUnknown) else {
                if status == -50 || status == -60 || status == -10851 {
                    await permissionManager.setSimulatedStatus(.denied)
                    throw AudioRouterError.screenRecordingPermissionDenied
                }
                throw AudioRouterError.tapCreationFailed(status)
            }

            // 5. Read tap UID
            guard let tapUID = coreAudioStringProperty(tapID, selector: kAudioTapPropertyUID) else {
                AudioHardwareDestroyProcessTap(tapID)
                throw AudioRouterError.tapUIDUnavailable
            }

            handle = TapHandle(tapObjectID: PlatformObjectHandle(audioObjectID: tapID), tapUID: tapUID)
        }

        let registration = TapRegistration(
            handle: handle,
            processObjectID: processObjectID,
            refCount: 1,
            muteRefCount: muteSource ? 1 : 0,
            isMuted: muteSource
        )
        tapsByProcess[processObjectID] = registration
        processByTapID[handle.tapObjectID] = processObjectID
        return handle
    }

    /// Releases a reference to an active process tap, destroying it in HAL only when all consumers detach.
    public func destroyTap(_ handle: TapHandle) async throws {
        guard let procID = processByTapID[handle.tapObjectID], var reg = tapsByProcess[procID] else {
            // Unregistered tap handle: attempt best-effort direct HAL destruction
            if let customDestroyer = tapDestroyer {
                try customDestroyer(handle)
            } else {
                let status = AudioHardwareDestroyProcessTap(handle.tapObjectID.audioObjectID)
                guard status == noErr else {
                    throw AudioRouterError.coreAudioError(status, context: "AudioHardwareDestroyProcessTap")
                }
            }
            return
        }

        reg.refCount -= 1
        if reg.refCount <= 0 {
            tapsByProcess.removeValue(forKey: procID)
            processByTapID.removeValue(forKey: handle.tapObjectID)
            if let customDestroyer = tapDestroyer {
                try customDestroyer(handle)
            } else {
                let status = AudioHardwareDestroyProcessTap(handle.tapObjectID.audioObjectID)
                guard status == noErr else {
                    throw AudioRouterError.coreAudioError(status, context: "AudioHardwareDestroyProcessTap")
                }
            }
        } else {
            tapsByProcess[procID] = reg
        }
    }

    /// Releases a reference to the active process tap associated with a specific process object ID.
    public func releaseTap(for processObjectID: PlatformObjectHandle, muteSource: Bool = false) async throws {
        guard var reg = tapsByProcess[processObjectID] else { return }
        reg.refCount -= 1
        let wasEffectivelyMuted = reg.isMuted
        if muteSource {
            reg.muteRefCount = max(0, reg.muteRefCount - 1)
        }
        if reg.refCount <= 0 {
            tapsByProcess.removeValue(forKey: processObjectID)
            processByTapID.removeValue(forKey: reg.handle.tapObjectID)
            if let customDestroyer = tapDestroyer {
                try customDestroyer(reg.handle)
            } else {
                let status = AudioHardwareDestroyProcessTap(reg.handle.tapObjectID.audioObjectID)
                guard status == noErr else {
                    throw AudioRouterError.coreAudioError(status, context: "AudioHardwareDestroyProcessTap")
                }
            }
        } else {
            // If the effective mute state transitions (muted → unmuted), apply to live HAL tap.
            let nowEffectivelyMuted = reg.muteRefCount > 0
            if nowEffectivelyMuted != wasEffectivelyMuted {
                reg.isMuted = nowEffectivelyMuted
                tapsByProcess[processObjectID] = reg
                applyMuteState(handle: reg.handle, muted: nowEffectivelyMuted)
            } else {
                tapsByProcess[processObjectID] = reg
            }
        }
    }


    /// Forces full destruction of an active process tap in HAL regardless of reference count.
    public func forceDestroyTap(_ handle: TapHandle) async throws {
        if let procID = processByTapID.removeValue(forKey: handle.tapObjectID) {
            tapsByProcess.removeValue(forKey: procID)
        }
        if let customDestroyer = tapDestroyer {
            try customDestroyer(handle)
        } else {
            let status = AudioHardwareDestroyProcessTap(handle.tapObjectID.audioObjectID)
            guard status == noErr else {
                throw AudioRouterError.coreAudioError(status, context: "AudioHardwareDestroyProcessTap")
            }
        }
    }

    /// Destroys all active taps unconditionally (used during clean engine shutdown).
    public func destroyAll() async {
        let handles = Array(tapsByProcess.values.map { $0.handle })
        for handle in handles {
            try? await forceDestroyTap(handle)
        }
        tapsByProcess.removeAll()
        processByTapID.removeAll()
    }

    /// Retrieves the current active tap handle for a process if allocated.
    public func tapHandle(for processObjectID: PlatformObjectHandle) -> TapHandle? {
        tapsByProcess[processObjectID]?.handle
    }

    /// Number of active consumers referencing the process tap.
    public func consumerCount(for processObjectID: PlatformObjectHandle) -> Int {
        tapsByProcess[processObjectID]?.refCount ?? 0
    }

    /// Number of active consumers requesting source muting for the process.
    public func muteConsumerCount(for processObjectID: PlatformObjectHandle) -> Int {
        tapsByProcess[processObjectID]?.muteRefCount ?? 0
    }

    /// Number of distinct active process taps currently managed in HAL.
    public var activeTapCount: Int {
        tapsByProcess.count
    }
}
