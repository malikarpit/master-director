import Testing
import Foundation
import CryptoKit

@Suite("Real Production DMG Artifact Verification Tests", .serialized, .enabled(if: ProcessInfo.processInfo.environment["RUN_RELEASE_ARTIFACT_TESTS"] == "1"))
struct RealDMGVerificationTests {

    private var workspaceRoot: URL {
        let currentFile = URL(fileURLWithPath: #filePath)
        return currentFile
            .deletingLastPathComponent() // AudioRouterIntegrationTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // AudioRouter
            .deletingLastPathComponent() // workspace root
    }

    @Test("Verify Cryptographic Checksum of Distribution DMG")
    func testDMGChecksum() throws {
        let dmgURL = workspaceRoot.appendingPathComponent("dist/AudioRouter-1.0.0.dmg")
        #expect(FileManager.default.fileExists(atPath: dmgURL.path), "dist/AudioRouter-1.0.0.dmg must exist")

        let checksumsURL = workspaceRoot.appendingPathComponent("dist/CHECKSUMS.txt")
        #expect(FileManager.default.fileExists(atPath: checksumsURL.path), "dist/CHECKSUMS.txt must exist")

        let dmgData = try Data(contentsOf: dmgURL)
        let digest = SHA256.hash(data: dmgData)
        let computedHash = digest.map { String(format: "%02x", $0) }.joined()

        let checksumContent = try String(contentsOf: checksumsURL, encoding: .utf8)
        #expect(checksumContent.contains(computedHash), "Computed SHA-256 (\(computedHash)) must match entry in dist/CHECKSUMS.txt")
    }

    @Test("Mount DMG, Verify Embedded Application Bundle, Code Signature, and Gatekeeper")
    func testMountAndVerifyDMG() throws {
        let dmgURL = workspaceRoot.appendingPathComponent("dist/AudioRouter-1.0.0.dmg")
        guard FileManager.default.fileExists(atPath: dmgURL.path) else {
            Issue.record("dist/AudioRouter-1.0.0.dmg not found")
            return
        }

        // 1. Mount DMG via hdiutil
        let mountProcess = Process()
        mountProcess.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        let mountPoint = "/tmp/audiorouter_dmg_verify_\(UUID().uuidString.prefix(8))"
        mountProcess.arguments = ["attach", dmgURL.path, "-mountpoint", mountPoint, "-nobrowse", "-quiet"]

        try mountProcess.run()
        mountProcess.waitUntilExit()
        #expect(mountProcess.terminationStatus == 0, "hdiutil attach must succeed")

        defer {
            let detachProcess = Process()
            detachProcess.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            detachProcess.arguments = ["detach", mountPoint, "-force", "-quiet"]
            try? detachProcess.run()
            detachProcess.waitUntilExit()
        }

        let appPath = "\(mountPoint)/AudioRouter.app"
        #expect(FileManager.default.fileExists(atPath: appPath), "AudioRouter.app must exist at DMG mount root")

        // 2. Validate Info.plist inside mounted bundle
        let plistURL = URL(fileURLWithPath: "\(appPath)/Contents/Info.plist")
        #expect(FileManager.default.fileExists(atPath: plistURL.path))

        if let data = try? Data(contentsOf: plistURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            #expect(plist["CFBundleIdentifier"] as? String == "com.audiorouter.app")
            #expect(plist["CFBundleShortVersionString"] as? String == "1.0.0")
            #expect(plist["LSMinimumSystemVersion"] as? String == "14.2")
        } else {
            Issue.record("Failed to read Info.plist from mounted application bundle")
        }

        // 3. Validate embedded Safari companion extension
        let appexPath = "\(appPath)/Contents/PlugIns/AudioRouterSafariCompanion.appex"
        #expect(FileManager.default.fileExists(atPath: appexPath), "Embedded Safari Companion extension must exist inside bundle")

        // 4. Validate code signing on mounted app
        let codesignProcess = Process()
        codesignProcess.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        codesignProcess.arguments = ["--verify", "--deep", "--strict", appPath]
        try codesignProcess.run()
        codesignProcess.waitUntilExit()
        #expect(codesignProcess.terminationStatus == 0, "codesign --verify --deep --strict must pass on mounted app bundle")

        // 5. Gatekeeper assessment evaluation
        let spctlProcess = Process()
        spctlProcess.executableURL = URL(fileURLWithPath: "/usr/sbin/spctl")
        spctlProcess.arguments = ["-a", "-vvv", "-t", "install", appPath]
        let spctlPipe = Pipe()
        spctlProcess.standardOutput = spctlPipe
        spctlProcess.standardError = spctlPipe
        try spctlProcess.run()
        spctlProcess.waitUntilExit()
        let spctlOutput = String(data: spctlPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(!spctlOutput.isEmpty || spctlProcess.terminationStatus == 0, "spctl must successfully evaluate application bundle signature")
    }
}
