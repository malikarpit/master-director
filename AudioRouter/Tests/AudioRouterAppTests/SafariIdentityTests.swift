import Testing
import Foundation
import AudioRouterCore
import AudioRouterPlatform
@testable import AudioRouterUI

@Suite("M14 Safari Identity & IPC Protocol Tests")
struct SafariIdentityTests {

    @Test("Gate 1: Safari Extension Manifest Validation")
    func testExtensionManifest() throws {
        // Read manifest.json relative to repository root
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // AudioRouterAppTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // AudioRouter
            .deletingLastPathComponent() // repo root
        let manifestURL = repoRoot.appendingPathComponent("SafariExtension/manifest.json")
        let data = try Data(contentsOf: manifestURL)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]

        #expect(json?["manifest_version"] as? Int == 3)
        #expect(json?["name"] as? String == "AudioRouter Safari Companion")

        let permissions = json?["permissions"] as? [String]
        #expect(permissions == ["tabs"]) // Strict privacy: tabs only!
    }

    @Test("Gate 2: Local IPC Wire Serialization & Handshake")
    func testIPCWiringAndSerialization() throws {
        let payload = BrowserTabPayload(
            tabID: "42",
            windowID: "1",
            url: "https://youtube.com/watch?v=123",
            origin: "youtube.com",
            title: "YouTube Video",
            isAudible: true
        )

        let msg = BrowserIPCMessage(method: .tabOpened, tab: payload)
        let serialized = try msg.serialize()
        let deserialized = try BrowserIPCMessage.deserialize(from: serialized)

        #expect(deserialized.jsonrpc == "2.0")
        #expect(deserialized.method == .tabOpened)
        #expect(deserialized.tab?.tabID == "42")
        #expect(deserialized.tab?.origin == "youtube.com")
        #expect(deserialized.tab?.isAudible == true)
    }

    @Test("Gate 3: Tab Identity Discovery Registers BrowserSourceIdentity")
    func testTabIdentityDiscovery() async {
        let service = SafariIntegrationService()

        let payload = BrowserTabPayload(
            tabID: "101",
            windowID: "2",
            url: "https://open.spotify.com",
            origin: "spotify.com",
            title: "Spotify Web Player",
            isAudible: true
        )

        await service.processIncomingMessage(BrowserIPCMessage(method: .tabOpened, tab: payload))

        let identities = await service.activeIdentities()
        #expect(identities.count == 1)

        let spotifyTab = identities.first
        #expect(spotifyTab?.tabID == "101")
        #expect(spotifyTab?.browser == .safari)
        #expect(spotifyTab?.origin == "spotify.com")
        #expect(spotifyTab?.isAudible == true)
    }

    @Test("Gate 4: Multi-Tab Distinguishability")
    func testMultiTabDistinguishability() async {
        let service = SafariIntegrationService()

        let tab1 = BrowserTabPayload(tabID: "1", url: "https://youtube.com", origin: "youtube.com", title: "YouTube", isAudible: true)
        let tab2 = BrowserTabPayload(tabID: "2", url: "https://spotify.com", origin: "spotify.com", title: "Spotify", isAudible: true)
        let tab3 = BrowserTabPayload(tabID: "3", url: "https://wikipedia.org", origin: "wikipedia.org", title: "Wikipedia", isAudible: false)

        await service.processIncomingMessage(BrowserIPCMessage(method: .tabOpened, tab: tab1))
        await service.processIncomingMessage(BrowserIPCMessage(method: .tabOpened, tab: tab2))
        await service.processIncomingMessage(BrowserIPCMessage(method: .tabOpened, tab: tab3))

        let identities = await service.activeIdentities()
        #expect(identities.count == 3)

        let tabIDs = Set(identities.map { $0.tabID })
        #expect(tabIDs == ["1", "2", "3"])
    }

    @Test("Gate 5: Navigation Metadata Update Preserves Identity Stability")
    func testNavigationUpdatesMetadata() async {
        let service = SafariIntegrationService()

        // Tab starts at YouTube
        let initial = BrowserTabPayload(tabID: "99", url: "https://youtube.com", origin: "youtube.com", title: "YouTube", isAudible: true)
        await service.processIncomingMessage(BrowserIPCMessage(method: .tabOpened, tab: initial))

        // Tab navigates to Vimeo
        let navigated = BrowserTabPayload(tabID: "99", url: "https://vimeo.com", origin: "vimeo.com", title: "Vimeo Video", isAudible: false)
        await service.processIncomingMessage(BrowserIPCMessage(method: .tabUpdated, tab: navigated))

        let identities = await service.activeIdentities()
        #expect(identities.count == 1) // Still exactly 1 tab!

        let updated = identities.first
        #expect(updated?.tabID == "99")
        #expect(updated?.origin == "vimeo.com")
        #expect(updated?.title == "Vimeo Video")
        #expect(updated?.isAudible == false)
    }
}
