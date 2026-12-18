import Foundation

/// Root configuration bundle persisted to disk, containing all user profiles and automation rules.
public struct AudioRouterConfiguration: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public var activeProfileID: ProfileID
    public var profiles: [Profile]
    public var automations: [AutomationRule]

    public init(
        schemaVersion: Int = AudioRouterConfiguration.currentSchemaVersion,
        activeProfileID: ProfileID,
        profiles: [Profile],
        automations: [AutomationRule] = []
    ) {
        self.schemaVersion = schemaVersion
        self.activeProfileID = activeProfileID
        self.profiles = profiles
        self.automations = automations
    }
}
