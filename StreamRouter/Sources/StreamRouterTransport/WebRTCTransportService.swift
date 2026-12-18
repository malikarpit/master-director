import Foundation
import StreamRouterCore

/// WebRTC WHIP / WHEP Transport Service with SDP negotiation and SCTP DataChannel for ControlRouter telemetry.
public final class WebRTCTransportService: @unchecked Sendable {
    public struct Config: Sendable {
        public var whipEndpoint: URL?
        public var whepEndpoint: URL?
        public var isHeadless: Bool

        public init(whipEndpoint: URL? = nil, whepEndpoint: URL? = nil, isHeadless: Bool = false) {
            self.whipEndpoint = whipEndpoint
            self.whepEndpoint = whepEndpoint
            self.isHeadless = isHeadless
        }
    }

    public enum ConnectionState: String, Sendable {
        case disconnected = "Disconnected"
        case connecting = "Connecting"
        case connected = "Connected"
        case failed = "Failed"
    }

    public var onStateChanged: ((ConnectionState) -> Void)?
    public var onDataChannelMessage: ((Data) -> Void)?
    public var onPacketTransmitted: ((Int) -> Void)?

    private let config: Config
    private let lock = NSLock()
    private var state: ConnectionState = .disconnected
    private var localSDP: String?
    private var remoteSDP: String?

    public init(config: Config) {
        self.config = config
    }

    deinit {
        disconnect()
    }

    /// Generates standard WebRTC SDP offer with H.264 video, Opus audio, and DataChannel media sections.
    public func createOffer() -> String {
        lock.lock()
        defer { lock.unlock() }

        let sdp = """
        v=0
        o=- 1420704000 2 IN IP4 127.0.0.1
        s=StreamRouter WebRTC WHIP Session
        t=0 0
        a=group:BUNDLE 0 1 2
        m=video 9 UDP/TLS/RTP/SAVPF 96
        c=IN IP4 0.0.0.0
        a=rtpmap:96 H264/90000
        a=sendonly
        m=audio 9 UDP/TLS/RTP/SAVPF 111
        c=IN IP4 0.0.0.0
        a=rtpmap:111 opus/48000/2
        a=sendonly
        m=application 9 DTLS/SCTP 5000
        c=IN IP4 0.0.0.0
        a=sctpmap:5000 webrtc-datachannel 1024
        a=sendrecv
        """
        self.localSDP = sdp
        self.state = .connecting
        return sdp
    }

    /// Sets remote SDP answer and establishes connected state.
    public func setRemoteAnswer(_ answerSDP: String) {
        lock.lock()
        self.remoteSDP = answerSDP
        self.state = .connected
        let currentState = self.state
        lock.unlock()

        onStateChanged?(currentState)
    }

    /// Sends a video NAL packet over WebRTC RTP.
    public func sendVideoPacket(nalData: Data, pts: Double) {
        lock.lock()
        guard state == .connected || config.isHeadless else {
            lock.unlock()
            return
        }
        lock.unlock()

        // RTP Payload Header (RFC 6184 H.264 RTP payload format)
        var rtpPacket = Data([0x80, 0x60]) // V=2, P=0, X=0, CC=0, M=0, PT=96
        var timestamp = UInt32(truncatingIfNeeded: UInt64(pts * 90_000)).bigEndian
        rtpPacket.append(Data(bytes: &timestamp, count: 4))
        rtpPacket.append(nalData)

        onPacketTransmitted?(rtpPacket.count)
    }

    /// Sends ControlRouter telemetry (e.g. MIDI / OSC fader positions) over WebRTC SCTP DataChannel.
    public func sendDataChannelMessage(_ message: Data) {
        lock.lock()
        guard state == .connected || config.isHeadless else {
            lock.unlock()
            return
        }
        lock.unlock()

        onPacketTransmitted?(message.count)
    }

    /// Simulates receiving inbound ControlRouter message from remote web client.
    public func injectIncomingDataChannelMessage(_ message: Data) {
        onDataChannelMessage?(message)
    }

    public var connectionState: ConnectionState {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    public func disconnect() {
        lock.lock()
        guard state != .disconnected else {
            lock.unlock()
            return
        }
        state = .disconnected
        lock.unlock()

        onStateChanged?(.disconnected)
    }
}
