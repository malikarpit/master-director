import XCTest
@testable import StreamRouterCore
@testable import StreamRouterSync

final class MultiDestinationStressTests: XCTestCase {
    func testEngineMultiDestinationLifecycleAndTelemetry() async throws {
        let engine = DefaultStreamRouterEngine(enableHardwareTaps: false)
        try await engine.start()

        let isRunning = await engine.isRunning
        XCTAssertTrue(isRunning)

        let sessionId = StreamSessionID("studio-master-feed")
        let videoDesc = VideoStreamDescriptor(
            width: 3840,
            height: 2160,
            fps: 60.0,
            codec: .h264,
            bitrateBps: 12_000_000
        )
        let audioDesc = AudioStreamDescriptor(
            sampleRate: 48_000,
            channelCount: 8,
            codec: .pcm24,
            bitrateBps: 2_304_000
        )
        let manifest = StreamManifest(
            id: sessionId,
            name: "4K Master Transmission Feed",
            video: videoDesc,
            audio: audioDesc,
            transports: [
                .ndi(channelName: "Mac Studio Main"),
                .srt(destinationHost: "127.0.0.1", port: 9000, latencyMs: 120, passphrase: "SecretKey123"),
                .webrtc(whipEndpoint: "https://broadcast.live/whip", authToken: nil),
                .rtmp(streamUrl: "rtmp://live.twitch.tv/app", streamKey: "live_test_key"),
                .aes67Rtp(multicastIp: "239.69.1.1", port: 5004)
            ]
        )

        // 1. Create Session
        try await engine.dispatch(.createSession(manifest))

        var snapshot = await engine.currentSnapshot
        XCTAssertEqual(snapshot.sessions.count, 1)
        XCTAssertEqual(snapshot.sessions.first?.activeTransports.count, 5)
        XCTAssertEqual(snapshot.totalOutboundMbps, 12.0)

        // 2. Mutate Bitrate dynamically
        try await engine.dispatch(.setDynamicBitrate(sessionId: sessionId, targetBps: 18_000_000))
        snapshot = await engine.currentSnapshot
        XCTAssertEqual(snapshot.sessions.first?.currentBitrateBps, 18_000_000)
        XCTAssertEqual(snapshot.totalOutboundMbps, 18.0)

        // 3. Update Program & Preview Tally
        try await engine.dispatch(.setTally(sessionId: sessionId, isProgram: true, isPreview: false))
        snapshot = await engine.currentSnapshot
        XCTAssertTrue(snapshot.sessions.first?.isProgramTally ?? false)
        XCTAssertFalse(snapshot.sessions.first?.isPreviewTally ?? true)

        // 4. Detach a transport
        try await engine.dispatch(.detachTransport(sessionId: sessionId, transport: .rtmp(streamUrl: "rtmp://live.twitch.tv/app", streamKey: "live_test_key")))
        snapshot = await engine.currentSnapshot
        XCTAssertEqual(snapshot.sessions.first?.activeTransports.count, 4)

        // 5. Destroy session
        try await engine.dispatch(.destroySession(sessionId))
        snapshot = await engine.currentSnapshot
        XCTAssertEqual(snapshot.sessions.count, 0)
        XCTAssertEqual(snapshot.totalOutboundMbps, 0.0)

        // 6. Stop engine
        try await engine.stop()
        let finalRunning = await engine.isRunning
        XCTAssertFalse(finalRunning)
    }
}
