import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterAudio

@Suite("M16 Hostile Configuration Corruption & Migration Acceptance Tests")
struct CorruptionRecoveryTests {

    @Test("Gate 7: Corrupt Quarantine - Truncated or zero-byte config file is safely moved to .corrupt.<timestamp>.json")
    func testGate7_CorruptQuarantine() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("corrupt_quarantine_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configURL = tempDir.appendingPathComponent("config.json")
        // Write half-written truncated JSON
        let truncatedJSON = "{\"schemaVersion\": 1, \"activeProfileID\": \"abc-123\", \"profiles\": ["
        try truncatedJSON.data(using: .utf8)!.write(to: configURL)

        let storage = ConfigurationStorage(fileURL: configURL)
        let loaded = try await storage.load()

        // Fallback returned valid presets
        #expect(!loaded.profiles.isEmpty)

        // Quarantine file must exist
        let contents = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        let corruptFiles = contents.filter { $0.contains(".corrupt.") && $0.hasSuffix(".json") }
        #expect(!corruptFiles.isEmpty, "Corrupt file should have been quarantined to config.corrupt.<ts>.json")
    }

    @Test("Gate 8: Backup Recovery - When primary configuration is corrupted, storage restores from config.bak seamlessly")
    func testGate8_BackupRecovery() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("backup_recovery_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configURL = tempDir.appendingPathComponent("config.json")
        let backupURL = tempDir.appendingPathComponent("config.bak")

        // 1. Create a valid custom configuration in backup
        let customProfile = Profile(
            id: ProfileID(),
            name: "Rescue Profile",
            routingIntent: []
        )
        let validConfig = AudioRouterConfiguration(
            activeProfileID: customProfile.id,
            profiles: [customProfile]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let validData = try encoder.encode(validConfig)
        try validData.write(to: backupURL)

        // 2. Corrupt primary config file with zero bytes
        try Data().write(to: configURL)

        let storage = ConfigurationStorage(fileURL: configURL)
        let loaded = try await storage.load()

        // Verify loaded config is from backup
        #expect(loaded.activeProfileID == customProfile.id)
        #expect(loaded.profiles.first?.name == "Rescue Profile")
    }

    @Test("Gate 9: Invalid Schema - Config with corrupted content falls back to safe default presets")
    func testGate9_InvalidSchema() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("invalid_schema_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configURL = tempDir.appendingPathComponent("config.json")
        // Write invalid JSON missing required fields
        let invalidJSON = "{\"schemaVersion\": 1, \"unknown_field\": 12345}"
        try invalidJSON.data(using: .utf8)!.write(to: configURL)

        let storage = ConfigurationStorage(fileURL: configURL)
        let loaded = try await storage.load()

        // Fallback generates immutable factory presets
        #expect(loaded.profiles.count >= 5)
        #expect(loaded.profiles.contains(where: { $0.name == "Default" }))
        #expect(loaded.profiles.contains(where: { $0.name == "Music" }))
    }

    @Test("Gate 10: Migration Safety - Future schema version is safely rejected without overwrite or quarantine")
    func testGate10_FutureSchemaGuard() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("future_schema_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configURL = tempDir.appendingPathComponent("config.json")
        let futureJSON = """
        {
            "schemaVersion": 999,
            "futureCapabilityToken": "xyz-super-feature",
            "activeProfileID": "future-id",
            "profiles": []
        }
        """
        try futureJSON.data(using: .utf8)!.write(to: configURL)

        let storage = ConfigurationStorage(fileURL: configURL)

        // Storage load must throw AudioRouterError.unsupportedSchemaVersion(999)
        do {
            _ = try await storage.load()
            Issue.record("Expected unsupportedSchemaVersion error to be thrown for future schema")
        } catch let error as AudioRouterError {
            if case .unsupportedSchemaVersion(let version) = error {
                #expect(version == 999)
            } else {
                Issue.record("Expected unsupportedSchemaVersion, got \(error)")
            }
        } catch {
            Issue.record("Expected AudioRouterError, got \(error)")
        }

        // CRITICAL INVARIANT: The future file MUST NOT be quarantined and MUST NOT be overwritten
        let contents = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        let corruptFiles = contents.filter { $0.contains(".corrupt.") }
        #expect(corruptFiles.isEmpty, "Future schema file must NOT be moved to quarantine!")

        let remainingData = try Data(contentsOf: configURL)
        let remainingString = String(data: remainingData, encoding: .utf8) ?? ""
        #expect(remainingString.contains("futureCapabilityToken"), "Future schema file must remain untouched on disk!")
    }
}
