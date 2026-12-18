import Testing
import Foundation
import AudioRouterCore
@testable import AudioRouterAudio

@Suite("M15 Profile Persistence & Serialization Acceptance Tests")
struct ProfilePersistenceTests {

    @Test("Gate 1: Platform Pointer Isolation - JSON excludes all ephemeral OS handles")
    func testPlatformPointerIsolation() throws {
        let presets = Presets.defaultPresets()
        let config = AudioRouterConfiguration(activeProfileID: presets[0].id, profiles: presets)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        let jsonString = String(data: data, encoding: .utf8)!

        // Assert strictly zero instances of platform pointers or Core Audio ephemeral handles
        #expect(!jsonString.contains("AudioObjectID"))
        #expect(!jsonString.contains("CATap"))
        #expect(!jsonString.contains("pid_t"))
        #expect(!jsonString.contains("objectID"))
        #expect(!jsonString.contains("tapUID"))
        #expect(!jsonString.contains("0x"))
    }

    @Test("Gate 2: Round-Trip Semantics - Canonical graph export, serialize, deserialize, rebind")
    func testRoundTripSemantics() throws {
        let route1 = RouteIntent(
            sourceSelector: .bundleID("com.spotify.client"),
            destinationSelector: .deviceName("AirPods Pro"),
            gain: 0.85,
            balance: -0.25,
            isMuted: false,
            isEnabled: true,
            channelMapping: .stereoDirect
        )
        let route2 = RouteIntent(
            sourceSelector: .processName("Slack"),
            destinationSelector: .systemDefaultOutput,
            gain: 1.0,
            balance: 0.0,
            isMuted: true,
            isEnabled: true,
            channelMapping: .stereoDirect
        )
        let route3 = RouteIntent(
            sourceSelector: .browserTab(origin: "youtube.com", titlePattern: "Music"),
            destinationSelector: .deviceUID("BuiltInSpeakerDevice"),
            gain: 0.60,
            balance: 0.5,
            isMuted: false,
            isEnabled: false,
            channelMapping: .stereoFoldDownMono
        )

        let originalProfile = Profile(
            name: "Test Studio Profile",
            isDefault: false,
            routingIntent: [route1, route2, route3]
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(originalProfile)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decodedProfile = try decoder.decode(Profile.self, from: data)

        #expect(decodedProfile.id == originalProfile.id)
        #expect(decodedProfile.name == originalProfile.name)
        #expect(decodedProfile.routingIntent.count == 3)

        // Route 1 Verification
        let r1 = decodedProfile.routingIntent[0]
        #expect(r1.sourceSelector == SourceSelector.bundleID("com.spotify.client"))
        #expect(r1.destinationSelector == DestinationSelector.deviceName("AirPods Pro"))
        #expect(r1.gain == 0.85)
        #expect(r1.balance == -0.25)
        #expect(!r1.isMuted)
        #expect(r1.isEnabled)

        // Route 2 Verification
        let r2 = decodedProfile.routingIntent[1]
        #expect(r2.sourceSelector == SourceSelector.processName("Slack"))
        #expect(r2.destinationSelector == DestinationSelector.systemDefaultOutput)
        #expect(r2.gain == 1.0)
        #expect(r2.isMuted)

        // Route 3 Verification
        let r3 = decodedProfile.routingIntent[2]
        #expect(r3.sourceSelector == SourceSelector.browserTab(origin: "youtube.com", titlePattern: "Music"))
        #expect(r3.destinationSelector == DestinationSelector.deviceUID("BuiltInSpeakerDevice"))
        #expect(r3.gain == 0.60)
        #expect(r3.balance == 0.5)
        #expect(!r3.isEnabled)
        #expect(r3.channelMapping == ChannelMapping.stereoFoldDownMono)
    }

    @Test("Gate 3: Explicit Schema Version - Carrying schemaVersion: 1 and rejecting unknown versions")
    func testExplicitSchemaVersion() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configFile = tempDir.appendingPathComponent("config.json")
        let storage = ConfigurationStorage(fileURL: configFile)

        // Verify clean default configuration writes schemaVersion == 1
        let defaultPresets = Presets.defaultPresets()
        let validConfig = AudioRouterConfiguration(
            schemaVersion: 1,
            activeProfileID: defaultPresets[0].id,
            profiles: defaultPresets
        )
        try await storage.save(validConfig)

        let loaded = try await storage.load()
        #expect(loaded.schemaVersion == 1)

        // Now test future unsupported schemaVersion 999
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let validData = try encoder.encode(validConfig)
        var jsonDict = try JSONSerialization.jsonObject(with: validData) as! [String: Any]
        jsonDict["schemaVersion"] = 999
        let futureData = try JSONSerialization.data(withJSONObject: jsonDict)
        try futureData.write(to: configFile)

        // Attempting to load must throw unsupportedSchemaVersion(999)
        do {
            _ = try await storage.load()
            #expect(Bool(false), "Should have thrown unsupportedSchemaVersion")
        } catch AudioRouterError.unsupportedSchemaVersion(let version) {
            #expect(version == 999)
        }
    }

    @Test("Gate 4: Invalid Profile Rejection - Out-of-bounds gain and pan reject without mutating state")
    func testInvalidProfileRejection() {
        // Out of bounds gain: -5.0
        let invalidGainIntent = RouteIntent(
            sourceSelector: .bundleID("com.apple.Music"),
            destinationSelector: .systemDefaultOutput,
            gain: -5.0,
            balance: 0.0
        )
        let invalidGainProfile = Profile(name: "Bad Gain", routingIntent: [invalidGainIntent])
        #expect(throws: AudioRouterError.self) {
            try invalidGainProfile.validate()
        }

        // Out of bounds balance: 2.5
        let invalidPanIntent = RouteIntent(
            sourceSelector: .bundleID("com.apple.Music"),
            destinationSelector: .systemDefaultOutput,
            gain: 1.0,
            balance: 2.5
        )
        let invalidPanProfile = Profile(name: "Bad Pan", routingIntent: [invalidPanIntent])
        #expect(throws: AudioRouterError.self) {
            try invalidPanProfile.validate()
        }

        // Empty profile name
        let emptyNameProfile = Profile(name: "   ", routingIntent: [])
        #expect(throws: AudioRouterError.self) {
            try emptyNameProfile.validate()
        }
    }

    @Test("Gate 7: Parameter Invariance - Gain, pan, mute, and mappings survive persistence")
    func testParameterInvariance() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configFile = tempDir.appendingPathComponent("config.json")
        let storage = ConfigurationStorage(fileURL: configFile)

        let swapMapping = ChannelMapping(mappings: [
            ChannelMap(inputChannel: 0, outputChannel: 1, gain: 1.0),
            ChannelMap(inputChannel: 1, outputChannel: 0, gain: 1.0)
        ])
        let intent = RouteIntent(
            sourceSelector: .bundleID("com.spotify.client"),
            destinationSelector: .deviceName("External DAC"),
            gain: 0.75,
            balance: -0.5,
            isMuted: true,
            isEnabled: true,
            channelMapping: swapMapping
        )
        let profile = Profile(name: "Invariance Test", routingIntent: [intent])
        let config = AudioRouterConfiguration(activeProfileID: profile.id, profiles: [profile])

        try await storage.save(config)
        let reloaded = try await storage.load()

        let reloadedProfile = try #require(reloaded.profiles.first)
        let reloadedIntent = try #require(reloadedProfile.routingIntent.first)

        #expect(reloadedIntent.gain == 0.75)
        #expect(reloadedIntent.balance == -0.5)
        #expect(reloadedIntent.isMuted == true)
        #expect(reloadedIntent.isEnabled == true)
        #expect(reloadedIntent.channelMapping == swapMapping)
    }

    @Test("Gate 8: Layout Separation - Mutating Cartesian node coordinates does not alter audio DSP parameters")
    func testLayoutSeparation() {
        let node1 = NodeID()
        let node2 = NodeID()
        let initialLayout: [NodeID: GraphPoint] = [
            node1: GraphPoint(x: 240, y: 180),
            node2: GraphPoint(x: 600, y: 400)
        ]

        var profile = Profile(
            name: "Layout Separation Test",
            routingIntent: [
                RouteIntent(
                    sourceSelector: .bundleID("com.spotify.client"),
                    destinationSelector: .deviceName("AirPods Pro"),
                    gain: 0.85,
                    balance: 0.0
                )
            ],
            layoutMetadata: initialLayout
        )

        // Mutate spatial layout coordinates
        profile.layoutMetadata[node1] = GraphPoint(x: 1024, y: 768)
        profile.layoutMetadata[node2] = GraphPoint(x: 1200, y: 900)

        // Verify audio routing parameters are completely identical
        #expect(profile.routingIntent.count == 1)
        #expect(profile.routingIntent[0].gain == 0.85)
        #expect(profile.routingIntent[0].balance == 0.0)
        #expect(profile.routingIntent[0].sourceSelector == .bundleID("com.spotify.client"))
        #expect(profile.routingIntent[0].destinationSelector == .deviceName("AirPods Pro"))

        // Verify spatial coordinates were updated independently
        #expect(profile.layoutMetadata[node1]?.x == 1024)
        #expect(profile.layoutMetadata[node1]?.y == 768)
    }
}
