import Foundation
import AudioRouterCore

/// Contract for persistent configuration storage.
public protocol ConfigurationStoring: Sendable {
    func load() async throws -> AudioRouterConfiguration
    func save(_ configuration: AudioRouterConfiguration) async throws
}

/// Actor managing persistent storage, atomic disk I/O, backups, and corrupted file recovery.
public actor ConfigurationStorage: ConfigurationStoring {

    public let fileURL: URL
    public let backupURL: URL
    private let fileManager = FileManager.default

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
            self.backupURL = fileURL.deletingPathExtension().appendingPathExtension("bak")
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let dir = appSupport.appendingPathComponent("AudioRouter", isDirectory: true)
            self.fileURL = dir.appendingPathComponent("config.json")
            self.backupURL = dir.appendingPathComponent("config.bak")
        }
    }

    /// Loads the stored configuration from disk, falling back to backup or default presets on corruption.
    public func load() async throws -> AudioRouterConfiguration {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            // First run: return clean default presets
            let presets = Presets.defaultPresets()
            let activeID = presets.first(where: { $0.isDefault })?.id ?? presets[0].id
            return AudioRouterConfiguration(activeProfileID: activeID, profiles: presets)
        }

        do {
            let data = try Data(contentsOf: fileURL)

            // 1. Inspect top-level schemaVersion before full decoding to safely guard future versions
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let version = json["schemaVersion"] as? Int,
               version > AudioRouterConfiguration.currentSchemaVersion {
                // Future schema version detected: NEVER quarantine and NEVER overwrite!
                throw AudioRouterError.unsupportedSchemaVersion(version)
            }

            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let config = try decoder.decode(AudioRouterConfiguration.self, from: data)

            guard config.schemaVersion <= AudioRouterConfiguration.currentSchemaVersion else {
                throw AudioRouterError.unsupportedSchemaVersion(config.schemaVersion)
            }
            return config
        } catch let error as AudioRouterError {
            throw error
        } catch {
            // Main config file corrupted or unreadable. Try backup file.
            if fileManager.fileExists(atPath: backupURL.path) {
                if let backupConfig = try? loadFromBackup() {
                    return backupConfig
                }
            }

            // Quarantine corrupted file to preserve forensic state
            let timestamp = Int(Date().timeIntervalSince1970)
            let corruptURL = fileURL.deletingPathExtension().appendingPathExtension("corrupt.\(timestamp).json")
            try? fileManager.moveItem(at: fileURL, to: corruptURL)

            // Fallback to default presets
            let presets = Presets.defaultPresets()
            let activeID = presets.first(where: { $0.isDefault })?.id ?? presets[0].id
            let fallbackConfig = AudioRouterConfiguration(activeProfileID: activeID, profiles: presets)
            try? await save(fallbackConfig)
            return fallbackConfig
        }
    }

    private func loadFromBackup() throws -> AudioRouterConfiguration {
        let data = try Data(contentsOf: backupURL)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let version = json["schemaVersion"] as? Int,
           version > AudioRouterConfiguration.currentSchemaVersion {
            throw AudioRouterError.unsupportedSchemaVersion(version)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let config = try decoder.decode(AudioRouterConfiguration.self, from: data)
        guard config.schemaVersion <= AudioRouterConfiguration.currentSchemaVersion else {
            throw AudioRouterError.unsupportedSchemaVersion(config.schemaVersion)
        }
        return config
    }

    /// Atomically persists the configuration to disk with a backup step.
    public func save(_ configuration: AudioRouterConfiguration) async throws {
        let dir = fileURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: dir.path) {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(configuration)

        // 1. Write to temporary sibling file
        let tempURL = dir.appendingPathComponent("config.tmp.\(UUID().uuidString).json")
        try data.write(to: tempURL, options: .atomic)

        // 2. Backup existing file
        if fileManager.fileExists(atPath: fileURL.path) {
            if fileManager.fileExists(atPath: backupURL.path) {
                try? fileManager.removeItem(at: backupURL)
            }
            try? fileManager.copyItem(at: fileURL, to: backupURL)
        }

        // 3. Atomically replace active file
        if fileManager.fileExists(atPath: fileURL.path) {
            _ = try fileManager.replaceItemAt(fileURL, withItemAt: tempURL, backupItemName: nil, options: [])
        } else {
            try fileManager.moveItem(at: tempURL, to: fileURL)
        }

        // 4. Ensure temp file cleaned up if still present
        if fileManager.fileExists(atPath: tempURL.path) {
            try? fileManager.removeItem(at: tempURL)
        }
    }
}
