import Foundation
import CoreMedia
import StreamRouterCore
import StreamRouterCodec
import StreamRouterTransport

/// Production actor orchestrator for the carrier-grade StreamRouter broadcast engine.
public actor DefaultStreamRouterEngine: StreamRouterEngineProtocol {
    public private(set) var isRunning: Bool = false

    private let enableHardwareTaps: Bool
    private let eventBus = StreamEventBus.shared
    private var sessionRecords: [StreamSessionID: StreamSessionRecord] = [:]

    // Subsystem instances per session
    private var videoEncoders: [StreamSessionID: HardwareVideoEncoder] = [:]
    private var audioEncoders: [StreamSessionID: AudioEncoder] = [:]
    private var rateControllers: [StreamSessionID: DynamicBitrateController] = [:]
    private var ndiTransports: [StreamSessionID: NDITransportService] = [:]
    private var srtTransports: [StreamSessionID: SRTTransportService] = [:]
    private var webrtcTransports: [StreamSessionID: WebRTCTransportService] = [:]
    private var rtmpTransports: [StreamSessionID: RTMPTransportService] = [:]
    private var aes67Transports: [StreamSessionID: AES67RTPTransportService] = [:]

    // Synchronization Clocks
    private let ptpClock = PTPMasterClock()
    private let avSync = AVSyncController()

    public init(enableHardwareTaps: Bool = true) {
        self.enableHardwareTaps = enableHardwareTaps
    }

    public var currentSnapshot: StreamRouterSnapshot {
        let records = Array(sessionRecords.values)
        let totalBits = records.reduce(0) { $0 + $1.currentBitrateBps }
        let mbps = Double(totalBits) / 1_000_000.0
        return StreamRouterSnapshot(
            isRunning: isRunning,
            sessions: records,
            totalOutboundMbps: mbps,
            timestamp: Date()
        )
    }

    public func start() async throws {
        guard !isRunning else { return }
        isRunning = true
        eventBus.emit(.engineStarted)
    }

    public func stop() async throws {
        guard isRunning else { return }
        try await dispatch(.stopAllSessions)
        isRunning = false
        eventBus.emit(.engineStopped)
    }

    public func events() -> AsyncStream<StreamRouterEvent> {
        eventBus.subscribe()
    }

    public func dispatch(_ command: StreamRouterCommand) async throws {
        switch command {
        case .createSession(let manifest):
            createSessionInternal(manifest)

        case .destroySession(let sessionId):
            destroySessionInternal(sessionId)

        case .attachTransport(let sessionId, let transport):
            attachTransportInternal(sessionId: sessionId, transport: transport)

        case .detachTransport(let sessionId, let transport):
            detachTransportInternal(sessionId: sessionId, transport: transport)

        case .setDynamicBitrate(let sessionId, let targetBps):
            setDynamicBitrateInternal(sessionId: sessionId, targetBps: targetBps)

        case .requestKeyframe(let sessionId):
            videoEncoders[sessionId]?.requestKeyframe()

        case .setTally(let sessionId, let isProgram, let isPreview):
            setTallyInternal(sessionId: sessionId, isProgram: isProgram, isPreview: isPreview)

        case .stopAllSessions:
            let ids = Array(sessionRecords.keys)
            for id in ids {
                destroySessionInternal(id)
            }
        }
    }

    // MARK: - Internal Session & Transport Management

    private func createSessionInternal(_ manifest: StreamManifest) {
        let sessionId = manifest.id
        let record = StreamSessionRecord(
            id: sessionId,
            manifest: manifest,
            activeTransports: manifest.transports,
            currentBitrateBps: manifest.video.bitrateBps
        )
        sessionRecords[sessionId] = record

        // Instantiate Video Encoder if hardware taps enabled
        if enableHardwareTaps {
            let videoEncoder = HardwareVideoEncoder(descriptor: manifest.video)
            try? videoEncoder.setup()
            videoEncoder.onEncodedData = { [weak self, sessionId] data, isKeyframe, pts in
                guard let self = self else { return }
                Task {
                    await self.handleEncodedVideo(sessionId: sessionId, data: data, isKeyframe: isKeyframe, pts: pts)
                }
            }
            videoEncoders[sessionId] = videoEncoder
        }

        // Instantiate Audio Encoder
        let audioEncoder = AudioEncoder(descriptor: manifest.audio)
        try? audioEncoder.setup()
        audioEncoder.onEncodedAudio = { [weak self, sessionId] data, pts in
            guard let self = self else { return }
            Task {
                await self.handleEncodedAudio(sessionId: sessionId, data: data, pts: pts)
            }
        }
        audioEncoders[sessionId] = audioEncoder

        // Instantiate Rate Controller
        let rateCtrl = DynamicBitrateController(config: .init(
            minBitrateBps: 1_000_000,
            maxBitrateBps: manifest.video.bitrateBps * 2,
            initialBitrateBps: manifest.video.bitrateBps
        ))
        rateCtrl.onBitrateChanged = { [weak self, sessionId] newBps, state in
            guard let self = self else { return }
            Task {
                await self.updateSessionBitrate(sessionId: sessionId, newBps: newBps)
            }
        }
        rateControllers[sessionId] = rateCtrl

        // Attach configured transports
        for transport in manifest.transports {
            setupTransportService(sessionId: sessionId, transport: transport)
        }

        eventBus.emit(.sessionCreated(manifest))
    }

    private func destroySessionInternal(_ sessionId: StreamSessionID) {
        videoEncoders[sessionId]?.teardown()
        videoEncoders.removeValue(forKey: sessionId)

        audioEncoders[sessionId]?.teardown()
        audioEncoders.removeValue(forKey: sessionId)

        rateControllers.removeValue(forKey: sessionId)

        ndiTransports[sessionId]?.stop()
        ndiTransports.removeValue(forKey: sessionId)

        srtTransports[sessionId]?.stop()
        srtTransports.removeValue(forKey: sessionId)

        webrtcTransports[sessionId]?.disconnect()
        webrtcTransports.removeValue(forKey: sessionId)

        rtmpTransports[sessionId]?.stop()
        rtmpTransports.removeValue(forKey: sessionId)

        aes67Transports[sessionId]?.stop()
        aes67Transports.removeValue(forKey: sessionId)

        sessionRecords.removeValue(forKey: sessionId)
        eventBus.emit(.sessionDestroyed(sessionId))
    }

    private func attachTransportInternal(sessionId: StreamSessionID, transport: NetworkTransportType) {
        guard var record = sessionRecords[sessionId] else { return }
        if !record.activeTransports.contains(transport) {
            record.activeTransports.append(transport)
            sessionRecords[sessionId] = record
            setupTransportService(sessionId: sessionId, transport: transport)
            eventBus.emit(.transportAttached(sessionId, transport))
        }
    }

    private func detachTransportInternal(sessionId: StreamSessionID, transport: NetworkTransportType) {
        guard var record = sessionRecords[sessionId] else { return }
        record.activeTransports.removeAll { $0 == transport }
        sessionRecords[sessionId] = record
        eventBus.emit(.transportDetached(sessionId, transport))
    }

    private func setupTransportService(sessionId: StreamSessionID, transport: NetworkTransportType) {
        switch transport {
        case .ndi(let name):
            let ndi = NDITransportService(channelName: name, isHeadless: !enableHardwareTaps)
            ndi.start()
            ndiTransports[sessionId] = ndi

        case .srt(let host, let port, let latency, let passphrase):
            let srt = SRTTransportService(config: .init(
                host: host,
                port: port,
                latencyMs: latency,
                passphrase: passphrase,
                isHeadless: !enableHardwareTaps
            ))
            srt.start()
            srtTransports[sessionId] = srt

        case .webrtc(let whipEndpoint, _):
            let whipURL = URL(string: whipEndpoint)
            let webrtc = WebRTCTransportService(config: .init(
                whipEndpoint: whipURL,
                isHeadless: !enableHardwareTaps
            ))
            webrtcTransports[sessionId] = webrtc

        case .rtmp(let url, let key):
            let rtmp = RTMPTransportService(config: .init(
                rtmpUrl: url,
                streamKey: key,
                isHeadless: !enableHardwareTaps
            ))
            rtmp.connect()
            rtmpTransports[sessionId] = rtmp

        case .aes67Rtp(let ip, let port):
            let aes67 = AES67RTPTransportService(config: .init(
                multicastAddress: ip,
                port: port,
                isHeadless: !enableHardwareTaps
            ))
            aes67.start()
            aes67Transports[sessionId] = aes67
        }
    }

    private func setDynamicBitrateInternal(sessionId: StreamSessionID, targetBps: Int) {
        guard var record = sessionRecords[sessionId] else { return }
        record.currentBitrateBps = targetBps
        sessionRecords[sessionId] = record
        videoEncoders[sessionId]?.setBitrate(targetBps)
        eventBus.emit(.bitrateAdapted(sessionId: sessionId, newBps: targetBps, rttMs: record.roundTripTimeMs, lossRatio: record.packetLossPercent))
    }

    private func updateSessionBitrate(sessionId: StreamSessionID, newBps: Int) {
        setDynamicBitrateInternal(sessionId: sessionId, targetBps: newBps)
    }

    private func setTallyInternal(sessionId: StreamSessionID, isProgram: Bool, isPreview: Bool) {
        guard var record = sessionRecords[sessionId] else { return }
        record.isProgramTally = isProgram
        record.isPreviewTally = isPreview
        sessionRecords[sessionId] = record

        ndiTransports[sessionId]?.setTally(program: isProgram, preview: isPreview)
        eventBus.emit(.tallyChanged(sessionId: sessionId, isProgram: isProgram, isPreview: isPreview))
    }

    // MARK: - Frame Ingress & Multi-Destination Egress Handlers

    public func feedVideoFrame(sessionId: StreamSessionID, pixelBuffer: CVPixelBuffer, pts: CMTime, duration: CMTime) {
        videoEncoders[sessionId]?.encode(pixelBuffer: pixelBuffer, pts: pts, duration: duration)
    }

    public func feedAudioSamples(sessionId: StreamSessionID, pcmSamples: [Float], frameCount: Int, pts: Double) {
        audioEncoders[sessionId]?.encode(pcmSamples: pcmSamples, frameCount: frameCount, pts: pts)
    }

    private func handleEncodedVideo(sessionId: StreamSessionID, data: Data, isKeyframe: Bool, pts: Double) {
        _ = avSync.updateVideoPTS(pts)

        // Egress to NDI
        ndiTransports[sessionId]?.sendVideoFrame(nalData: data, isKeyframe: isKeyframe, pts: pts)

        // Egress to SRT
        _ = srtTransports[sessionId]?.send(payload: data)

        // Egress to WebRTC
        webrtcTransports[sessionId]?.sendVideoPacket(nalData: data, pts: pts)

        // Egress to RTMP
        rtmpTransports[sessionId]?.sendVideoTag(nalData: data, isKeyframe: isKeyframe, ptsMs: UInt32(pts * 1000.0))

        if isKeyframe {
            eventBus.emit(.keyframeEmitted(sessionId: sessionId, pts: pts))
        }
    }

    private func handleEncodedAudio(sessionId: StreamSessionID, data: Data, pts: Double) {
        _ = avSync.updateAudioPTS(pts)

        // Egress to NDI
        ndiTransports[sessionId]?.sendAudioFrame(pcmData: data, channels: 2, sampleRate: 48000, pts: pts)

        // Egress to RTMP
        rtmpTransports[sessionId]?.sendAudioTag(aacData: data, ptsMs: UInt32(pts * 1000.0))

        // Egress to AES67
        aes67Transports[sessionId]?.sendAudioPacket(pcm24Samples: data)
    }
}
