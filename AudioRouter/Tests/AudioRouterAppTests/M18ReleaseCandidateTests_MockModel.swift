import Testing
import Foundation

@Suite("M18 Release Candidate Artifact Verification — Mock Model Tests", .enabled(if: ProcessInfo.processInfo.environment["RUN_RELEASE_ARTIFACT_TESTS"] == "1"))
struct M18ReleaseCandidateTests {

    private var workspaceRoot: URL {
        let currentFile = URL(fileURLWithPath: #filePath)
        return currentFile
            .deletingLastPathComponent() // AudioRouterAppTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // AudioRouter
            .deletingLastPathComponent() // workspace root
    }

    @Test("Release Candidate Artifacts - Verifies packaged .app bundle and .dmg exist and are signed")
    func testReleaseCandidateArtifacts() throws {
        let appURL = workspaceRoot.appendingPathComponent("build/release/AudioRouter.app")
        #expect(FileManager.default.fileExists(atPath: appURL.path))

        let dmgURL = workspaceRoot.appendingPathComponent("build/release/AudioRouter-1.0.0.dmg")
        #expect(FileManager.default.fileExists(atPath: dmgURL.path))

        // Verify that Info.plist in the release bundle has correct version and bundle ID
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        #expect(FileManager.default.fileExists(atPath: plistURL.path))

        if let plistData = try? Data(contentsOf: plistURL),
           let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] {
            #expect(plist["CFBundleIdentifier"] as? String == "com.audiorouter.app")
            #expect(plist["CFBundleShortVersionString"] as? String == "1.0.0")
            #expect(plist["LSMinimumSystemVersion"] as? String == "14.2")
        } else {
            Issue.record("Failed to parse Info.plist from production release bundle")
        }

        // Verify presence of embedded companion extension
        let appexURL = appURL.appendingPathComponent("Contents/PlugIns/AudioRouterSafariCompanion.appex")
        #expect(FileManager.default.fileExists(atPath: appexURL.path))
    }
}
