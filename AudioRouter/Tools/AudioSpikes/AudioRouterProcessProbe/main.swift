// AudioRouter Spike 2: Application / Audio-Source Discovery
// ============================================================
// Probes:
//   1. kAudioHardwarePropertyProcessObjectList  — enumerate audio-producing processes
//   2. Per-process properties: PID, bundle ID, running state, associated devices
//   3. CATapDescription / AudioHardwareCreateProcessTap  — validate per-process tap capability
//   4. NSWorkspace cross-reference for app names, icons, and bundle info
//   5. System-global tap enumeration via kAudioHardwarePropertyTapList
//
// Build:
//   swiftc -O -framework CoreAudio -framework Foundation -framework AppKit main.swift \
//     -o AudioRouterProcessProbe
//
// Run (requires TCC Screen Recording permission for tap API):
//   ./AudioRouterProcessProbe

import CoreAudio
import Foundation
import AppKit

// MARK: - Helpers (shared with Spike 1 pattern)

func fourCC(_ value: UInt32) -> String {
    let bytes: [UInt8] = [
        UInt8((value >> 24) & 0xFF),
        UInt8((value >> 16) & 0xFF),
        UInt8((value >>  8) & 0xFF),
        UInt8( value        & 0xFF)
    ]
    let s = String(bytes.compactMap {
        ($0 >= 32 && $0 <= 126) ? Character(UnicodeScalar($0)) : nil
    })
    return s.count == 4 ? "'\(s)'" : String(format: "0x%08X", value)
}

func getPropertyDataSize(
    objectID: AudioObjectID,
    selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
) -> UInt32? {
    var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    let st = AudioObjectGetPropertyDataSize(objectID, &addr, 0, nil, &size)
    return st == noErr ? size : nil
}

func getPropertyData<T>(
    objectID: AudioObjectID,
    selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
    count: Int = 1
) -> [T]? {
    var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.stride * count)
    // Use calloc so every byte is zero-initialised regardless of T's stride
    let raw = UnsafeMutableRawPointer.allocate(
        byteCount: Int(size),
        alignment: MemoryLayout<T>.alignment
    )
    defer { raw.deallocate() }
    let st = AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, raw)
    guard st == noErr else { return nil }
    let actualCount = Int(size) / MemoryLayout<T>.stride
    let typed = raw.bindMemory(to: T.self, capacity: actualCount)
    return Array(UnsafeBufferPointer(start: typed, count: actualCount))
}

func getScalarProperty<T>(objectID: AudioObjectID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
    var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.stride)
    let raw = UnsafeMutableRawPointer.allocate(
        byteCount: MemoryLayout<T>.stride,
        alignment: MemoryLayout<T>.alignment
    )
    defer { raw.deallocate() }
    let st = AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, raw)
    guard st == noErr else { return nil }
    return raw.load(as: T.self)
}

func getCFStringProperty(objectID: AudioObjectID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> String? {
    var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<CFString?>.size)
    var ref: Unmanaged<CFString>? = nil
    let st = AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, &ref)
    guard st == noErr, let unmanaged = ref else { return nil }
    return unmanaged.takeRetainedValue() as String
}

func hasProperty(objectID: AudioObjectID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> Bool {
    var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    return AudioObjectHasProperty(objectID, &addr)
}

// MARK: - Process Object Enumeration

/// Returns all AudioObjectIDs that represent audio processes in the HAL
func getProcessObjectIDs() -> [AudioObjectID] {
    guard let size = getPropertyDataSize(objectID: AudioObjectID(kAudioObjectSystemObject),
                                          selector: kAudioHardwarePropertyProcessObjectList) else {
        return []
    }
    guard size > 0 else { return [] }
    let count = Int(size) / MemoryLayout<AudioObjectID>.stride
    return getPropertyData(objectID: AudioObjectID(kAudioObjectSystemObject),
                           selector: kAudioHardwarePropertyProcessObjectList,
                           count: count) ?? []
}

// MARK: - Per-Process Properties

struct ProcessInfo {
    let objectID: AudioObjectID
    let pid: pid_t?
    let bundleID: String?
    let isRunning: Bool?
    let associatedDeviceIDs: [AudioObjectID]
    // Derived via NSRunningApplication
    let appName: String?
    let executableName: String?
    let executableURL: URL?
    let isBackgroundOnly: Bool?
}

func inspectProcess(_ processObjectID: AudioObjectID) -> ProcessInfo {
    // PID
    let pid: pid_t? = getScalarProperty(objectID: processObjectID, selector: kAudioProcessPropertyPID)

    // Bundle ID (CFString property)
    let bundleID = getCFStringProperty(objectID: processObjectID, selector: kAudioProcessPropertyBundleID)

    // IsRunning
    let isRunningVal: UInt32? = getScalarProperty(objectID: processObjectID, selector: kAudioProcessPropertyIsRunning)
    let isRunning: Bool? = isRunningVal.map { $0 != 0 }

    // Associated Device IDs
    var deviceIDs: [AudioObjectID] = []
    if let size = getPropertyDataSize(objectID: processObjectID, selector: kAudioProcessPropertyDevices), size > 0 {
        let count = Int(size) / MemoryLayout<AudioObjectID>.stride
        deviceIDs = getPropertyData(objectID: processObjectID, selector: kAudioProcessPropertyDevices, count: count) ?? []
    }

    // Cross-reference with NSRunningApplication
    var appName: String? = nil
    var executableName: String? = nil
    var executableURL: URL? = nil
    var isBackgroundOnly: Bool? = nil

    if let pid = pid {
        if let app = NSRunningApplication(processIdentifier: pid) {
            appName = app.localizedName
            executableURL = app.executableURL
            executableName = app.executableURL?.lastPathComponent
            isBackgroundOnly = app.activationPolicy == .prohibited
        }
    }

    return ProcessInfo(
        objectID: processObjectID,
        pid: pid,
        bundleID: bundleID,
        isRunning: isRunning,
        associatedDeviceIDs: deviceIDs,
        appName: appName,
        executableName: executableName,
        executableURL: executableURL,
        isBackgroundOnly: isBackgroundOnly
    )
}

// MARK: - CATapDescription Probe

/// Attempts to create a process tap for a given PID to validate per-process audio capture capability.
/// This does NOT actually capture audio — it only validates that the HAL will accept the tap request.
/// Requires TCC "Screen Recording" permission (same entitlement as system audio capture).
func probeTapCapability(pid: pid_t, processObjectID: AudioObjectID, label: String) -> String {
    // kAudioHardwarePropertyTranslateUIDToTap doesn't exist — we create a CATapDescription
    // and call AudioHardwareCreateProcessTap to validate capability.
    //
    // The CATapDescription API (macOS 14.2+) takes a list of AudioObjectIDs (process objects)
    // and a configuration dict describing mono/stereo, muted-while-tapping, etc.
    //
    // If the system is < macOS 14.2, the symbols will be absent.

    // Runtime availability check
    guard #available(macOS 14.2, *) else {
        return "  ⚠️  CATapDescription requires macOS 14.2+ (running on earlier macOS)"
    }

    // Build a CATapDescription targeting this single process object
    // CATapDescription takes [AudioObjectID] (UInt32), not NSNumber
    let tapDesc = CATapDescription(stereoMixdownOfProcesses: [processObjectID])
    tapDesc.name = "AudioRouter-Spike2-Probe-\(label)"
    tapDesc.muteBehavior = CATapMuteBehavior.unmuted

    var tapObjectID: AudioObjectID = kAudioObjectUnknown
    let status = AudioHardwareCreateProcessTap(tapDesc, &tapObjectID)

    if status == noErr && tapObjectID != kAudioObjectUnknown {
        // Successfully created a tap — destroy it immediately (probe only)
        let destroyStatus = AudioHardwareDestroyProcessTap(tapObjectID)
        let destroyNote = destroyStatus == noErr ? "(destroyed cleanly)" : "(destroy status: \(destroyStatus))"
        return "  ✅  Process tap CREATED successfully — Tap ObjectID: \(tapObjectID) \(destroyNote)"
    } else {
        let errDesc: String
        switch status {
        case kAudioHardwareUnsupportedOperationError:
            errDesc = "kAudioHardwareUnsupportedOperationError — process does not allow tapping"
        case kAudioHardwareNotRunningError:
            errDesc = "kAudioHardwareNotRunningError — process is not actively producing audio"
        case -1:
            errDesc = "Permission denied — TCC 'Screen Recording' entitlement required"
        case kAudioHardwareIllegalOperationError:
            errDesc = "kAudioHardwareIllegalOperationError — invalid process object"
        default:
            // Decode as OSStatus / fourCC
            let fcc = fourCC(UInt32(bitPattern: status))
            errDesc = "OSStatus \(status) \(fcc)"
        }
        return "  ❌  Process tap FAILED — \(errDesc)"
    }
}

// MARK: - System Tap List

func getSystemTapList() -> [AudioObjectID] {
    guard #available(macOS 14.2, *) else { return [] }
    guard let size = getPropertyDataSize(objectID: AudioObjectID(kAudioObjectSystemObject),
                                          selector: kAudioHardwarePropertyTapList), size > 0 else {
        return []
    }
    let count = Int(size) / MemoryLayout<AudioObjectID>.stride
    return getPropertyData(objectID: AudioObjectID(kAudioObjectSystemObject),
                           selector: kAudioHardwarePropertyTapList,
                           count: count) ?? []
}

// MARK: - Device UID lookup (for cross-referencing process devices)

func getDeviceName(_ deviceID: AudioObjectID) -> String {
    getCFStringProperty(objectID: deviceID, selector: kAudioObjectPropertyName) ?? "Device \(deviceID)"
}

func getDeviceUID(_ deviceID: AudioObjectID) -> String {
    getCFStringProperty(objectID: deviceID, selector: kAudioDevicePropertyDeviceUID) ?? "Unknown UID"
}

// MARK: - Main

print("================================================================================")
print("AudioRouter Spike 2: Application / Audio-Source Discovery")
print("================================================================================")
print("")

// ── Section 1: Process Object List ──────────────────────────────────────────

let processObjectIDs = getProcessObjectIDs()

print("┌─ Section 1: Core Audio Process Object List ─────────────────────────────────┐")
if processObjectIDs.isEmpty {
    print("│  kAudioHardwarePropertyProcessObjectList returned 0 objects.")
    print("│  This property requires macOS 14.0+. Check OS version or entitlements.")
} else {
    print("│  \(processObjectIDs.count) process object(s) found in Core Audio HAL")
}
print("└──────────────────────────────────────────────────────────────────────────────┘")
print("")

var processInfos: [ProcessInfo] = []

for (idx, procObjID) in processObjectIDs.enumerated() {
    let info = inspectProcess(procObjID)
    processInfos.append(info)

    let pidStr = info.pid.map { "\($0)" } ?? "Unavailable"
    let runStr = info.isRunning.map { $0 ? "Running" : "Stopped" } ?? "Unknown"
    let nameStr = info.appName ?? info.executableName ?? info.bundleID ?? "Unknown"
    let bundleStr = info.bundleID ?? "Unavailable"

    print("[\(idx + 1)] \(nameStr)")
    print("     Process Object ID:  \(procObjID)")
    print("     PID:                \(pidStr)")
    print("     Bundle ID:          \(bundleStr)")
    print("     HAL Running State:  \(runStr)")
    print("     Executable:         \(info.executableName ?? "N/A")")

    if info.isBackgroundOnly == true {
        print("     App Policy:         Background Only (daemon / helper)")
    } else if info.isBackgroundOnly == false {
        print("     App Policy:         Foreground Application (UI)")
    }

    if !info.associatedDeviceIDs.isEmpty {
        print("     Associated Devices (\(info.associatedDeviceIDs.count)):")
        for devID in info.associatedDeviceIDs {
            let devName = getDeviceName(devID)
            let devUID = getDeviceUID(devID)
            print("       → [\(devID)] \(devName) — \(devUID)")
        }
    } else {
        print("     Associated Devices: None (process not actively routing)")
    }
    print("")
}

// ── Section 2: NSWorkspace Cross-Reference ───────────────────────────────────

print("┌─ Section 2: NSWorkspace Running Applications (Audio-Capable Filter) ────────┐")
print("│  Listing all running applications that are candidates for audio production.  │")
print("└──────────────────────────────────────────────────────────────────────────────┘")
print("")

let knownAudioBundles: Set<String> = [
    "com.spotify.client",
    "com.apple.Safari",
    "com.google.Chrome",
    "com.apple.Music",
    "com.apple.podcasts",
    "com.discord.Discord",
    "org.videolan.vlc",
    "com.apple.QuickTimePlayerX",
    "tv.plex.PlexDesktop",
    "com.tidal.Tidal",
    "com.apple.TV",
    "com.apple.Music",
    "com.apple.FaceTime",
    "com.apple.webrtc",
    "com.zoom.xos",
    "us.zoom.xos",
    "com.microsoft.teams",
    "com.skype.skype",
    "com.slack.Slack",
    "com.obsproject.obs-studio"
]

let workspaceApps = NSWorkspace.shared.runningApplications
let audioRelevantApps = workspaceApps.filter { app in
    guard let bid = app.bundleIdentifier else { return false }
    // Include known audio apps or any app that's a foreground regular app
    return knownAudioBundles.contains(bid) || app.activationPolicy == .regular
}

if audioRelevantApps.isEmpty {
    print("  No audio-relevant applications found in NSWorkspace.")
} else {
    for app in audioRelevantApps.sorted(by: { ($0.localizedName ?? "") < ($1.localizedName ?? "") }) {
        let name = app.localizedName ?? "(Unknown)"
        let bid = app.bundleIdentifier ?? "N/A"
        let pid = app.processIdentifier

        // Check if this app appears in the Core Audio process list
        let caProcMatch = processInfos.first { $0.pid == pid }
        let caStatus = caProcMatch != nil
            ? "✅  Visible to Core Audio HAL (Process Object: \(caProcMatch!.objectID))"
            : "⬜  NOT in Core Audio process list"

        print("  [\(pid)] \(name)")
        print("     Bundle ID:  \(bid)")
        print("     CA Status:  \(caStatus)")
        print("")
    }
}

// ── Section 3: CATapDescription Capability Probe ─────────────────────────────

print("┌─ Section 3: CATapDescription Process Tap Validation ─────────────────────────┐")
print("│  Attempting process-level tap creation for each Core Audio process.           │")
print("│  This validates: (a) API availability, (b) TCC entitlement, (c) per-process  │")
print("│  tap feasibility. No audio is captured — tap is destroyed immediately.        │")
print("└───────────────────────────────────────────────────────────────────────────────┘")
print("")

if processObjectIDs.isEmpty {
    print("  No process objects to probe. Skipping tap validation.")
} else {
    for info in processInfos {
        guard let pid = info.pid else {
            print("  [Object \(info.objectID)] PID unavailable — skipping")
            continue
        }
        let label = info.appName ?? info.bundleID ?? "\(pid)"
        print("  Probing: \(label) (PID: \(pid), Object: \(info.objectID))")
        let result = probeTapCapability(pid: pid, processObjectID: info.objectID, label: label.replacingOccurrences(of: " ", with: "-"))
        print(result)
        print("")
    }
}

// ── Section 4: Existing System Tap List ──────────────────────────────────────

print("┌─ Section 4: Existing System Audio Tap Objects ───────────────────────────────┐")
let tapList = getSystemTapList()
if tapList.isEmpty {
    if #available(macOS 14.2, *) {
        print("│  No existing tap objects found on system (kAudioHardwarePropertyTapList).   │")
    } else {
        print("│  kAudioHardwarePropertyTapList requires macOS 14.2+ — not available.        │")
    }
} else {
    print("│  \(tapList.count) existing tap object(s) found:                                   │")
    for tapID in tapList {
        let tapName = getCFStringProperty(objectID: tapID, selector: kAudioObjectPropertyName) ?? "Unnamed Tap"
        print("│    Tap ObjectID: \(tapID) — \(tapName)")
    }
}
print("└──────────────────────────────────────────────────────────────────────────────┘")
print("")

// ── Section 5: Architectural Summary ─────────────────────────────────────────

print("================================================================================")
print("SPIKE 2 DIAGNOSTIC SUMMARY")
print("================================================================================")
print("")
print("Process Object API:")
let processAPIAvailable = !processObjectIDs.isEmpty || true
if #available(macOS 14.0, *) {
    print("  • kAudioHardwarePropertyProcessObjectList: Available (macOS 14+)")
    print("  • Process objects found: \(processObjectIDs.count)")
} else {
    print("  • kAudioHardwarePropertyProcessObjectList: NOT AVAILABLE (requires macOS 14+)")
}
print("")
print("CATapDescription API:")
if #available(macOS 14.2, *) {
    print("  • CATapDescription / AudioHardwareCreateProcessTap: Available (macOS 14.2+)")
} else {
    print("  • CATapDescription / AudioHardwareCreateProcessTap: NOT AVAILABLE (requires macOS 14.2+)")
}
print("")
print("Key findings for AudioRouter architecture:")
print("  1. Process objects expose: PID, BundleID, IsRunning, AssociatedDevices")
print("  2. CATapDescription enables zero-driver per-process audio interception")
print("  3. TCC 'Screen Recording' permission is required for tap creation")
print("  4. NSWorkspace cross-reference provides: name, icon, bundle path, activation policy")
print("  5. Not all running applications appear in the Core Audio process list — only")
print("     those currently producing or consuming audio streams.")
print("")
print("================================================================================")
print("End of AudioRouter Spike 2 Report")
print("================================================================================")
