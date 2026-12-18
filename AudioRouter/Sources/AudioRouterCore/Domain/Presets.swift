import Foundation

/// Factory generating out-of-the-box system presets.
/// Presets are standard Profile instances with zero hardcoded runtime privileges.
public enum Presets {

    public static func defaultPresets() -> [Profile] {
        [
            makeDefault(),
            makeMusic(),
            makeGaming(),
            makeMeetings(),
            makeStudy(),
            makeDevelopment()
        ]
    }

    public static func makeDefault() -> Profile {
        Profile(
            name: "Default",
            isDefault: true,
            routingIntent: []
        )
    }

    public static func makeMusic() -> Profile {
        Profile(
            name: "Music",
            routingIntent: [
                RouteIntent(
                    sourceSelector: .bundleID("com.spotify.client"),
                    destinationSelector: .transportType(.bluetooth),
                    gain: 0.85,
                    balance: 0.0,
                    isEnabled: true
                ),
                RouteIntent(
                    sourceSelector: .bundleID("com.apple.Music"),
                    destinationSelector: .transportType(.bluetooth),
                    gain: 0.85,
                    balance: 0.0,
                    isEnabled: true
                ),
                RouteIntent(
                    sourceSelector: .systemDefault,
                    destinationSelector: .transportType(.builtIn),
                    gain: 0.80,
                    balance: 0.0,
                    isEnabled: true
                )
            ],
            destinationPreferences: [
                DestinationPreference(priority: 100, selector: .transportType(.bluetooth)),
                DestinationPreference(priority: 50, selector: .transportType(.builtIn))
            ]
        )
    }

    public static func makeGaming() -> Profile {
        Profile(
            name: "Gaming",
            routingIntent: [
                RouteIntent(
                    sourceSelector: .bundleID("com.hnc.Discord"),
                    destinationSelector: .transportType(.bluetooth),
                    gain: 0.90,
                    balance: 0.0,
                    isEnabled: true
                ),
                RouteIntent(
                    sourceSelector: .processName("Game"),
                    destinationSelector: .transportType(.bluetooth),
                    gain: 1.0,
                    balance: 0.0,
                    isEnabled: true
                )
            ]
        )
    }

    public static func makeMeetings() -> Profile {
        Profile(
            name: "Meetings",
            routingIntent: [
                RouteIntent(
                    sourceSelector: .bundleID("us.zoom.xos"),
                    destinationSelector: .transportType(.bluetooth),
                    gain: 1.0,
                    balance: 0.0,
                    isEnabled: true
                ),
                RouteIntent(
                    sourceSelector: .bundleID("com.microsoft.teams2"),
                    destinationSelector: .transportType(.bluetooth),
                    gain: 1.0,
                    balance: 0.0,
                    isEnabled: true
                ),
                RouteIntent(
                    sourceSelector: .bundleID("com.tinyspeck.slackmacgap"),
                    destinationSelector: .transportType(.bluetooth),
                    gain: 0.95,
                    balance: 0.0,
                    isEnabled: true
                ),
                RouteIntent(
                    sourceSelector: .browserTab(origin: "meet.google.com", titlePattern: nil),
                    destinationSelector: .transportType(.bluetooth),
                    gain: 1.0,
                    balance: 0.0,
                    isEnabled: true
                ),
                RouteIntent(
                    sourceSelector: .bundleID("com.spotify.client"),
                    destinationSelector: .transportType(.builtIn),
                    gain: 0.0,
                    isMuted: true,
                    isEnabled: false
                )
            ]
        )
    }

    public static func makeStudy() -> Profile {
        Profile(
            name: "Study",
            routingIntent: [
                RouteIntent(
                    sourceSelector: .bundleID("com.spotify.client"),
                    destinationSelector: .transportType(.bluetooth),
                    gain: 0.70,
                    balance: 0.0,
                    isEnabled: true
                ),
                RouteIntent(
                    sourceSelector: .browserTab(origin: "youtube.com", titlePattern: nil),
                    destinationSelector: .transportType(.bluetooth),
                    gain: 0.0,
                    isMuted: true,
                    isEnabled: false
                )
            ]
        )
    }

    public static func makeDevelopment() -> Profile {
        Profile(
            name: "Development",
            routingIntent: [
                RouteIntent(
                    sourceSelector: .bundleID("com.apple.Terminal"),
                    destinationSelector: .transportType(.builtIn),
                    gain: 0.60,
                    balance: 0.0,
                    isEnabled: true
                ),
                RouteIntent(
                    sourceSelector: .bundleID("com.spotify.client"),
                    destinationSelector: .transportType(.bluetooth),
                    gain: 0.80,
                    balance: 0.0,
                    isEnabled: true
                )
            ]
        )
    }
}
