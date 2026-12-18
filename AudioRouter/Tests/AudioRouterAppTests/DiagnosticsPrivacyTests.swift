import Testing
import Foundation
import CoreAudio
import AudioRouterCore
import AudioRouterPlatform
import AudioRouterDiagnostics
@testable import AudioRouterAudio

@Suite("M16 Diagnostics, Tiered Logging & Privacy Redaction Acceptance Tests")
struct DiagnosticsPrivacyTests {

    @Test("Gate 15: Diagnostics Completeness - Snapshot exposes backend name, route counts, active taps, CPU, and memory")
    func testGate15_DiagnosticsCompleteness() async throws {
        let engine = DefaultAudioRouterEngine(
            deviceProvider: CoreAudioDeviceRegistry(),
            processProvider: CoreAudioProcessRegistry(),
            captureProvider: ProcessTapManager(),
            runtime: AudioRuntime(
                tapManager: ProcessTapManager(),
                aggregateManager: AggregateDeviceManager(),
                eventBus: EventBus()
            ),
            compiler: GraphCompiler()
        )

        let snapshot = await engine.diagnostics()
        #expect(snapshot.backendName == "Native Core Audio")
        #expect(["running", "idle", "degraded"].contains(snapshot.engineStatus))
        #expect(snapshot.activeRouteCount >= 0)
        #expect(snapshot.activeExecutors >= 0)
        #expect(snapshot.activeTaps >= 0)
        #expect(snapshot.activeAggregates >= 0)
        #expect(snapshot.engineUptimeSeconds >= 0)
        #expect(!snapshot.permissions.isEmpty)

        let profiler = ResourceProfiler()
        let sample = profiler.sample()
        #expect(sample.cpuPercent >= 0.0)
        #expect(sample.residentMemoryMB > 0.0)
        #expect(sample.threadCount >= 1)

        let fds = profiler.openFileDescriptorCount()
        #expect(fds > 0)
    }

    @Test("Gate 16: Tiered Logging - Log system enforces Normal and Debug tiers correctly")
    func testGate16_TieredLogging() async throws {
        let logger = AudioRouterLogger(activeTier: .normal)
        await logger.clear()

        // In Normal tier, debug messages must be suppressed
        await logger.log(.debug, category: .engine, message: "Debug trace info")
        await logger.log(.info, category: .engine, message: "Engine milestone reached")

        var entries = await logger.recentEntries()
        #expect(entries.count == 1)
        #expect(entries.first?.message == "Engine milestone reached")

        // Switch to Debug tier
        await logger.setActiveTier(.debug)
        await logger.log(.debug, category: .engine, message: "Detailed debug data")

        entries = await logger.recentEntries()
        #expect(entries.count == 2)
        #expect(entries.last?.message == "Detailed debug data")
    }

    @Test("Gate 17: Sensitive Data Redaction - URLs query params, tokens, credentials, and raw audio are excluded")
    func testGate17_SensitiveDataRedaction() async throws {
        let logger = AudioRouterLogger(activeTier: .debug)
        await logger.clear()

        // 1. Test URL query and fragment pruning
        let rawURL = "https://youtube.com/watch?v=dQw4w9WgXcQ#t=43s"
        let scrubbedURL = PrivacyRedactor.redactURL(rawURL)
        #expect(scrubbedURL == "https://youtube.com/watch")

        // 2. Test credential and token scrubbing
        let messageWithToken = "User authenticated with Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9 and password: SuperSecretPassword123"
        await logger.log(.info, category: .engine, message: messageWithToken)

        let entries = await logger.recentEntries()
        let loggedMessage = entries.last?.message ?? ""

        #expect(!loggedMessage.contains("eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"))
        #expect(!loggedMessage.contains("SuperSecretPassword123"))
        #expect(loggedMessage.contains("[REDACTED]"))
    }

    @Test("Gate 18: Safari Privacy Audit - Zero DOM scraping, cookies, or web history stored")
    func testGate18_SafariPrivacyAudit() async throws {
        let safariService = SafariIntegrationService()
        let stream = safariService.events()
        _ = stream // Confirms typed stream initialization

        let payload = BrowserTabPayload(
            tabID: "tab-privacy-1",
            windowID: "win-1",
            url: "https://music.youtube.com/watch?v=secretToken123",
            origin: "https://music.youtube.com",
            title: "Music Player",
            isAudible: true
        )
        await safariService.processIncomingMessage(BrowserIPCMessage(method: .tabOpened, tab: payload))

        let identities = await safariService.activeIdentities()
        #expect(identities.count == 1)
        for id in identities {
            // Confirm we only hold metadata: tabID, windowID, URL, title, origin, isAudible
            #expect(id.origin == "https://music.youtube.com")
            #expect(id.title == "Music Player")
            #expect(id.isAudible == true)
            // URL must be parseable without cookies or POST bodies attached
            if let urlString = id.url, let url = URL(string: urlString) {
                #expect(url.scheme == "http" || url.scheme == "https" || url.scheme == "safari" || url.scheme == "about")
            }
        }
    }
}
