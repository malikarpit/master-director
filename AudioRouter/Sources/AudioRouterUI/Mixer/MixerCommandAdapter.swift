import Foundation
import AudioRouterCore

/// Pure transformations between domain snapshots, UI presentation models, and decibel scales.
public enum MixerCommandAdapter {
    // ── Decibel Mathematics ──

    public static let minDB: Float = -60.0
    public static let maxDB: Float = 12.0
    public static let unityDB: Float = 0.0

    /// Converts linear gain (0.0 ... 3.98) to decibels (-60.0 ... +12.0 dB).
    public static func linearToDB(_ linear: Float) -> Float {
        if linear <= 0.0001 {
            return -Float.infinity
        }
        let db = 20.0 * log10(linear)
        return max(minDB, min(maxDB, db))
    }

    /// Converts decibels to linear gain. Returns 0.0 for <= -60.0 dB.
    public static func dbToLinear(_ db: Float) -> Float {
        if db.isInfinite && db < 0 || db <= minDB {
            return 0.0
        }
        return pow(10.0, db / 20.0)
    }

    /// Formats a dB float value into a clean display string (e.g. "+0.0 dB", "-12.5 dB", "-∞ dB").
    public static func formatDB(_ db: Float) -> String {
        if db.isInfinite && db < 0 || db <= minDB {
            return "-∞ dB"
        }
        if db >= 0.0 {
            return String(format: "+%.1f dB", db)
        } else {
            return String(format: "%.1f dB", db)
        }
    }

    // ── Snapshot to Presentation Adapters ──

    public static func buildDestinations(from snapshot: AudioRouterSnapshot) -> [MixerDestination] {
        let routesByDestination = Dictionary(grouping: snapshot.routes, by: { $0.destinationID })

        return snapshot.destinations.map { dest in
            let incoming = routesByDestination[dest.id]?.map { $0.sourceID } ?? []
            return MixerDestination(
                id: dest.id,
                title: dest.displayName,
                kind: dest.kind,
                capabilities: dest.capabilities,
                availability: dest.availability,
                isDefault: false,
                incomingSourceIDs: incoming
            )
        }.sorted { $0.title < $1.title }
    }

    public static func buildChannels(
        from snapshot: AudioRouterSnapshot,
        destinations: [MixerDestination]
    ) -> [MixerChannel] {
        let destMap = Dictionary(uniqueKeysWithValues: destinations.map { ($0.id, $0.title) })
        let routesBySource = Dictionary(grouping: snapshot.routes, by: { $0.sourceID })

        // Partition standard sources vs child browser tabs
        let tabSources = snapshot.sources.filter { $0.identity.identityScope == .browserTab }
        let standardSources = snapshot.sources.filter { $0.identity.identityScope != .browserTab }

        // Build child tab items for Safari
        let safariTabItems: [MixerTabItem] = tabSources.map { tab in
            MixerTabItem(
                id: tab.identity.browserIdentity?.tabID ?? tab.id.rawValue.uuidString,
                title: tab.displayName,
                origin: tab.identity.browserIdentity?.origin,
                url: tab.identity.browserIdentity?.url,
                isAudible: tab.identity.browserIdentity?.isAudible ?? false,
                isIndependentlyRoutable: tab.capabilities.independentlyRoutable
            )
        }

        var channels: [MixerChannel] = standardSources.map { src in
            let domainRoutes = routesBySource[src.id] ?? []
            let mixerRoutes: [MixerRoute] = domainRoutes.map { r in
                let destName = destMap[r.destinationID] ?? "Unknown Output"
                let db = linearToDB(r.gain)
                return MixerRoute(
                    id: r.id,
                    sourceID: r.sourceID,
                    destinationID: r.destinationID,
                    destinationName: destName,
                    gain: r.gain,
                    gainDB: db,
                    balance: r.balance,
                    isMuted: r.isMuted,
                    isEnabled: r.enabled,
                    actualState: r.actualState,
                    desiredState: r.desiredState,
                    failureReason: r.failureReason,
                    failureReasonCode: r.failureReasonCode
                )
            }

            let bundleID = src.identity.bundleIdentifier
            let icon = iconForSource(bundleID: bundleID, kind: src.kind)

            let isSafari = (bundleID == "com.apple.Safari" || bundleID == "com.apple.WebKit.GPU")
            let childTabs = isSafari ? safariTabItems : []

            return MixerChannel(
                id: src.id,
                title: src.displayName,
                subtitle: bundleID ?? (src.identity.processIdentifier.map { "PID \($0)" } ?? nil),
                iconName: icon,
                bundleIdentifier: bundleID,
                kind: src.kind,
                availability: src.availability,
                activeRoutes: mixerRoutes,
                childTabs: childTabs
            )
        }

        // If tabs exist but no standard Safari process has been discovered yet,
        // create a synthesized Safari channel to display discovered tabs.
        let hasSafariChannel = channels.contains { $0.bundleIdentifier == "com.apple.Safari" || $0.bundleIdentifier == "com.apple.WebKit.GPU" }
        if !safariTabItems.isEmpty && !hasSafariChannel {
            let synthesizedSafari = MixerChannel(
                id: SourceID(),
                title: "Safari",
                subtitle: "com.apple.Safari",
                iconName: "safari.fill",
                bundleIdentifier: "com.apple.Safari",
                kind: .application,
                availability: .available,
                activeRoutes: [],
                childTabs: safariTabItems
            )
            channels.append(synthesizedSafari)
        }

        return channels.sorted { c1, c2 in
            // Sort available sources or active routes first
            let c1Active = c1.isAvailable || !c1.activeRoutes.isEmpty
            let c2Active = c2.isAvailable || !c2.activeRoutes.isEmpty
            if c1Active != c2Active {
                return c1Active && !c2Active
            }

            // User-facing apps (Safari, Spotify, Music) prioritized over internal daemons
            let c1Daemon = (c1.bundleIdentifier?.hasPrefix("com.apple.") == true &&
                           c1.bundleIdentifier != "com.apple.Safari" &&
                           c1.bundleIdentifier != "com.apple.WebKit.GPU" &&
                           c1.bundleIdentifier != "com.apple.Music") || c1.title.isEmpty
            let c2Daemon = (c2.bundleIdentifier?.hasPrefix("com.apple.") == true &&
                           c2.bundleIdentifier != "com.apple.Safari" &&
                           c2.bundleIdentifier != "com.apple.WebKit.GPU" &&
                           c2.bundleIdentifier != "com.apple.Music") || c2.title.isEmpty
            if c1Daemon != c2Daemon {
                return !c1Daemon && c2Daemon
            }

            return c1.title.localizedCaseInsensitiveCompare(c2.title) == .orderedAscending
        }
    }

    private static func iconForSource(bundleID: String?, kind: SourceKind) -> String {
        guard let bundle = bundleID?.lowercased() else {
            switch kind {
            case .application, .process: return "app.fill"
            case .deviceInput: return "mic.fill"
            case .virtual, .bus: return "square.stack.3d.down.right.fill"
            }
        }

        if bundle.contains("spotify") { return "music.note" }
        if bundle.contains("safari") || bundle.contains("webkit") { return "safari.fill" }
        if bundle.contains("discord") || bundle.contains("slack") { return "bubble.left.and.bubble.right.fill" }
        if bundle.contains("tone") || bundle.contains("synthesizer") { return "waveform" }
        if bundle.contains("music") || bundle.contains("itunes") { return "music.quarternote.3" }
        if bundle.contains("chrome") || bundle.contains("browser") { return "globe" }
        if bundle.contains("zoom") || bundle.contains("teams") { return "video.fill" }
        return "app.fill"
    }
}
