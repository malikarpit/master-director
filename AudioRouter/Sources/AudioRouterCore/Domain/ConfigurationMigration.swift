import Foundation

/// Errors encountered during configuration schema inspection and migration.
public enum MigrationError: Error, Equatable, Sendable {
    case unsupportedFutureVersion(Int)
    case corruptedPayload(String)
}

/// Pure migration pipeline for AudioRouter configuration schemas.
public struct ConfigurationMigrator: Sendable {
    public static let currentVersion = AudioRouterConfiguration.currentSchemaVersion

    public init() {}

    /// Inspects the top-level schemaVersion without performing full graph deserialization.
    public static func inspectVersion(from data: Data) throws -> Int {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MigrationError.corruptedPayload("Root is not a valid JSON dictionary")
        }
        guard let version = json["schemaVersion"] as? Int else {
            throw MigrationError.corruptedPayload("Missing schemaVersion property in root object")
        }
        return version
    }

    /// Migrates or deserializes configuration data.
    /// If version is from the future, throws unsupportedFutureVersion without modifying data.
    public static func migrate(data: Data) throws -> AudioRouterConfiguration {
        let version = try inspectVersion(from: data)
        guard version <= currentVersion else {
            throw MigrationError.unsupportedFutureVersion(version)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(AudioRouterConfiguration.self, from: data)
    }
}
